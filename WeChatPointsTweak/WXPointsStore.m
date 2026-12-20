//
//  WXPointsStore.m
//  WeChatPoints
//

#import "WXMemberUI.h"
#import "WXPointsStore.h"
#import "WXFreightStore.h"
#import "WXPluginBridge.h"
#import "WXConfig.h"
#import "WXSettings.h"
#import "WXContactHelper.h"
#import "WXMemberCommand.h"
#import "WXSyncService.h"
#import "WXAppLock.h"
#import "WXUIHelper.h"
#import "../Repurchase/WXRepurchaseCommon.h"
#import "../Repurchase/WXRepurchaseEngine.h"
#import <Security/SecRandom.h>
#import <CommonCrypto/CommonCryptor.h>
#import <CommonCrypto/CommonDigest.h>
#import <CommonCrypto/CommonHMAC.h>
#import <CommonCrypto/CommonKeyDerivation.h>
#import <UIKit/UIKit.h>
#import <math.h>
#import <stdatomic.h>
#import <string.h>

NSString * const WXMemberCustomerDidMergeNotification = @"WXMemberCustomerDidMergeNotification";
NSString * const WXPointsDidPullCloudNotification = @"WXPointsDidPullCloudNotification";
NSString * const WXMemberDelayedSaveFailedNotification = @"WXMemberDelayedSaveFailedNotification";

static atomic_bool WXRecoveryBlocked;

BOOL WXMemberRecoveryBlocked(void) {
    return atomic_load(&WXRecoveryBlocked);
}

@implementation WXPointsRecord
@end

@interface WXPointsStore ()
@property (nonatomic, strong) NSMutableDictionary *db;   // wxid -> @{ @"points":NSNumber, @"alias":String, @"records":[dict] }
@property (nonatomic, strong) NSRecursiveLock *lock;
@property (atomic) NSUInteger ledgerRevision;
@property (nonatomic, copy) NSDictionary *cachedFollowUpLedger;
@property (nonatomic, strong) dispatch_queue_t ioQueue;  // 串行写盘队列，避免主线程卡顿
@property (nonatomic, assign) BOOL flushPending;         // 是否有待合并的写盘任务
@property (nonatomic, assign) BOOL dirty;                // 内存数据是否尚未落盘
@property (nonatomic, strong) NSMutableDictionary *mergedMap; // 旧 wxid -> 合并后 wxid（独立文件，不污染客户列表）
@property (nonatomic, strong) NSMutableOrderedSet<NSString *> *cloudSeenIDs; // 已入账的云端 record_id 幂等集合
@property (nonatomic, copy) NSArray<NSDictionary *> *cachedOperationLogs;
/// 把截断溢出的流水归档到 backups/archive/records_YYYY-MM.csv（调用时已持锁）。
/// 归档失败返回 NO，调用方必须保留原记录、不静默丢弃。
- (BOOL)archiveOverflowRecords:(NSArray<NSDictionary *> *)overflow forWxid:(NSString *)wxid;
/// 组装一条同步事件 dict：基础字段 + 该客户的同步资料（H3：alias/province/city，
/// 只带非空值）。注意：必须在未持有 _lock 时调用，避免通讯录读取重入死锁。
- (NSDictionary *)syncEventDictionaryWithRecordID:(NSString *)recordID wxid:(NSString *)wxid
    delta:(NSInteger)delta meters:(NSInteger)meters kind:(NSString *)kind
    note:(NSString *)note stamp:(NSTimeInterval)stamp;
/// 待补发认领码登记文件（wxpoints_pending_claim.plist，wxid 数组）。
- (NSString *)pendingClaimPath;
- (NSString *)cloudSeenPath;
- (NSString *)cloudCheckpointPath;
- (NSMutableOrderedSet<NSString *> *)readCloudSeenIDs_unlocked;
- (NSDictionary<NSString *, NSNumber *> *)readCloudCheckpoints_unlockedValid:(BOOL *)valid;
- (NSString *)transactionSyncPath;
- (NSString *)clearBackupMarkerPath;
- (NSString *)restoreStagingPath;
- (NSString *)backupWithFileName_unlocked;
- (BOOL)backup_unlocked;
- (NSString *)saveBackup_unlocked:(NSData *)data;
- (BOOL)recoverFileTransaction_unlocked;
- (BOOL)commitFiles_unlocked:(NSArray<NSString *> *)paths preferences:(NSArray<NSString *> *)keys
                      apply:(BOOL (^)(void))apply error:(NSError **)error;
- (void)publishLedgerChange_unlocked;
@end

static NSDateFormatter *WXStoreDateFormatter(NSString *dateFormat) {
    NSDateFormatter *f = [NSDateFormatter new];
    f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    f.calendar = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
    f.timeZone = [NSTimeZone timeZoneWithName:@"Asia/Shanghai"];
    f.dateFormat = dateFormat;
    return f;
}

static NSData *WXStorePlist(id object) {
    if (!object) return nil;
    return [NSPropertyListSerialization dataWithPropertyList:object
        format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
}

static NSData *WXStoreDigest(NSData *bytes) {
    if (!bytes || bytes.length > UINT32_MAX) return nil;
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(bytes.bytes, (CC_LONG)bytes.length, digest);
    return [NSData dataWithBytes:digest length:sizeof(digest)];
}

static NSDictionary *WXStoreFileUndo(NSArray<NSString *> *paths) {
    NSMutableDictionary *snapshot = [NSMutableDictionary dictionary];
    for (NSString *path in paths) {
        NSError *error = nil;
        NSData *data = [NSData dataWithContentsOfFile:path options:0 error:&error];
        if (!data && !([error.domain isEqual:NSCocoaErrorDomain] && error.code == NSFileReadNoSuchFileError)) return nil;
        snapshot[path] = data ? @{@"data":data} : @{};
    }
    return snapshot;
}

static NSError *WXStoreError(NSString *message) {
    return [NSError errorWithDomain:@"WXMemberStore" code:1 userInfo:@{NSLocalizedDescriptionKey:message}];
}

static NSSet<NSString *> *WXBackupPreferenceKeys(void) {
    return [NSSet setWithArray:@[@"WXP_MonthlyMetersGoal", @"WXP_MonthlyFreightBudgetCents",
        @"WXFreightDefaultExpiration", @"WXFreightDefaultCustomDay", @"WXP_AppLockGraceMinutes", WXOrderParamsPreference]];
}

static const NSUInteger WXBackupMaxBytes = 128 * 1024 * 1024;
static const unsigned char WXBackupMagic[] = {'W','X','B','K',2};

// v2 uses independent AES-256 and HMAC-SHA256 keys. Authenticate the header and ciphertext before decrypting.
static NSData *WXBackupCrypt(NSData *input, NSString *password, BOOL encrypt, NSError **error) {
    const size_t headerLength = sizeof(WXBackupMagic) + 16 + kCCBlockSizeAES128;
    const size_t tagLength = 32;
    NSData *passwordData = [password dataUsingEncoding:NSUTF8StringEncoding];
    NSUInteger maxInput = encrypt ? WXBackupMaxBytes - headerLength - tagLength - kCCBlockSizeAES128 : WXBackupMaxBytes;
    if (!passwordData.length || (encrypt && password.length < 8) || !input.length || input.length > maxInput ||
        (!encrypt && (input.length <= headerLength + tagLength || memcmp(input.bytes, WXBackupMagic, sizeof(WXBackupMagic)) != 0))) {
        if (error) *error = WXStoreError(encrypt ? @"请使用至少 8 个字符的备份密码。" : @"备份格式或密码无效。");
        return nil;
    }
    NSMutableData *header = encrypt ? [NSMutableData dataWithLength:headerLength] : nil;
    if (encrypt) {
        memcpy(header.mutableBytes, WXBackupMagic, sizeof(WXBackupMagic));
        if (SecRandomCopyBytes(kSecRandomDefault, headerLength - sizeof(WXBackupMagic),
            (unsigned char *)header.mutableBytes + sizeof(WXBackupMagic)) != errSecSuccess) {
            if (error) *error = WXStoreError(@"无法生成备份加密随机数。");
            return nil;
        }
    }
    const unsigned char *bytes = encrypt ? header.bytes : input.bytes;
    unsigned char keys[64] = {0};
    NSData *output = nil;
    if (CCKeyDerivationPBKDF(kCCPBKDF2, passwordData.bytes, passwordData.length, bytes + sizeof(WXBackupMagic),
        16, kCCPRFHmacAlgSHA256, 600000, keys, sizeof(keys)) == kCCSuccess) {
        size_t cipherLength = encrypt ? input.length : input.length - headerLength - tagLength;
        unsigned char tag[32];
        unsigned char difference = 0;
        if (!encrypt) {
            CCHmac(kCCHmacAlgSHA256, keys + 32, 32, bytes, input.length - tagLength, tag);
            for (size_t i = 0; i < tagLength; i++) difference |= tag[i] ^ bytes[input.length - tagLength + i];
        }
        if (!difference) {
            NSMutableData *body = [NSMutableData dataWithLength:cipherLength + kCCBlockSizeAES128];
            size_t used = 0;
            CCCryptorStatus status = CCCrypt(encrypt ? kCCEncrypt : kCCDecrypt, kCCAlgorithmAES,
                kCCOptionPKCS7Padding, keys, 32, bytes + sizeof(WXBackupMagic) + 16,
                encrypt ? input.bytes : bytes + headerLength, cipherLength, body.mutableBytes, body.length, &used);
            if (status == kCCSuccess) {
                body.length = used;
                if (encrypt) {
                    [header appendData:body];
                    CCHmac(kCCHmacAlgSHA256, keys + 32, 32, header.bytes, header.length, tag);
                    [header appendBytes:tag length:tagLength];
                    output = header;
                } else output = body;
            }
        }
    }
    volatile unsigned char *wipe = keys;
    for (size_t i = 0; i < sizeof(keys); i++) wipe[i] = 0;
    if (!output && error) *error = WXStoreError(encrypt ? @"备份加密失败。" : @"备份密码错误或文件已损坏，数据未更改。");
    return output;
}

static BOOL WXBackupMatches(id value, id rule, NSUInteger depth) {
    if (!value || depth > 24) return NO;
    if ([rule isKindOfClass:NSArray.class]) {
        if (![value isKindOfClass:NSArray.class]) return NO;
        for (id item in value) if (!WXBackupMatches(item, [rule firstObject], depth + 1)) return NO;
        return YES;
    }
    if ([rule isKindOfClass:NSDictionary.class]) {
        if (![value isKindOfClass:NSDictionary.class]) return NO;
        for (id key in value) {
            if (![key isKindOfClass:NSString.class] || ![key length] ||
                !WXBackupMatches(value[key], rule[key] ?: rule[@"*"], depth + 1)) return NO;
        }
        return YES;
    }
    if (!rule || ![value isKindOfClass:rule]) return NO;
    if ([value isKindOfClass:NSNumber.class]) {
        double number = [value doubleValue];
        return isfinite(number) && fabs(number) <= 9007199254740991.0;
    }
    return YES;
}

static BOOL WXCloudInteger(id value) {
    if (!WXBackupMatches(value, NSNumber.class, 0)) return NO;
    double number = [value doubleValue];
    return number == trunc(number);
}

static BOOL WXIsValidCloudCheckpoints(NSDictionary *checkpoints, BOOL *outFenced) {
    if (!WXBackupMatches(checkpoints, @{@"*":NSNumber.class}, 0)) return NO;
    BOOL fenced = (checkpoints.count == 1 && [checkpoints[@"unverifiedRestore"] isEqual:@0]);
    if (outFenced) *outFenced = fenced;
    if (fenced) return YES;
    if (checkpoints.count > 1) return NO;
    for (NSString *key in checkpoints) {
        if ([key rangeOfString:@"^[0-9a-f]{64}$" options:NSRegularExpressionSearch].location == NSNotFound ||
            !WXCloudInteger(checkpoints[key]) || [checkpoints[key] longLongValue] < 0) {
            return NO;
        }
    }
    return YES;
}

static NSString *WXConfiguredPullScopeKey(WXSyncService *sync) {
    NSString *raw = [NSString stringWithFormat:@"%@|cloud", sync.baseURL ?: @""];
    return [WXSyncService sha256HexString:raw];
}

static BOOL WXRecordAccountingEquivalent(NSDictionary *a, NSDictionary *b) {
    NSString *kindA = [a[@"kind"] isKindOfClass:NSString.class] ? a[@"kind"] : @"";
    NSString *kindB = [b[@"kind"] isKindOfClass:NSString.class] ? b[@"kind"] : @"";
    NSString *dateA = [a[@"date"] isKindOfClass:NSString.class] ? a[@"date"] : @"";
    NSString *dateB = [b[@"date"] isKindOfClass:NSString.class] ? b[@"date"] : @"";
    NSString *repA = [a[@"cloudRep"] isKindOfClass:NSString.class] ? a[@"cloudRep"] : @"";
    NSString *repB = [b[@"cloudRep"] isKindOfClass:NSString.class] ? b[@"cloudRep"] : @"";
    return [a[@"delta"] integerValue] == [b[@"delta"] integerValue] &&
        [a[@"meters"] integerValue] == [b[@"meters"] integerValue] &&
        [kindA isEqualToString:kindB] &&
        [dateA isEqualToString:dateB] &&
        [a[@"stamp"] doubleValue] == [b[@"stamp"] doubleValue] &&
        [a[@"reversed"] boolValue] == [b[@"reversed"] boolValue] &&
        [a[@"reversedAt"] doubleValue] == [b[@"reversedAt"] doubleValue] &&
        [a[@"fromCloud"] boolValue] == [b[@"fromCloud"] boolValue] &&
        [repA isEqualToString:repB] &&
        [a[@"referralCount"] unsignedIntegerValue] == [b[@"referralCount"] unsignedIntegerValue] &&
        [a[@"referralRate"] unsignedIntegerValue] == [b[@"referralRate"] unsignedIntegerValue];
}

static BOOL WXLedgerHasPostBackupMutations(NSDictionary *currentLedger,
                                           NSDictionary *currentAliases,
                                           NSDictionary *backupLedger,
                                           NSDictionary *backupAliases) {
    for (NSString *source in currentAliases) {
        id target = currentAliases[source];
        if (![backupAliases[source] isEqual:target]) return YES;
    }
    for (NSString *wxid in currentLedger) {
        NSDictionary *curBucket = currentLedger[wxid];
        if (![curBucket isKindOfClass:NSDictionary.class]) return YES;
        NSArray *curRecs = curBucket[@"records"];
        if (![curRecs isKindOfClass:NSArray.class]) return YES;
        NSDictionary *bakBucket = backupLedger[wxid];
        if (![bakBucket isKindOfClass:NSDictionary.class]) {
            if (curRecs.count > 0 ||
                [curBucket[@"points"] integerValue] != 0 ||
                [curBucket[@"meters"] integerValue] != 0 ||
                [curBucket[@"redemptionCount"] unsignedIntegerValue] != 0 ||
                [curBucket[@"referralCount"] unsignedIntegerValue] != 0) {
                return YES;
            }
            continue;
        }
        if ([curBucket[@"points"] integerValue] != [bakBucket[@"points"] integerValue] ||
            [curBucket[@"meters"] integerValue] != [bakBucket[@"meters"] integerValue] ||
            [curBucket[@"redemptionCount"] unsignedIntegerValue] != [bakBucket[@"redemptionCount"] unsignedIntegerValue] ||
            [curBucket[@"referralCount"] unsignedIntegerValue] != [bakBucket[@"referralCount"] unsignedIntegerValue]) {
            return YES;
        }
        NSArray *bakRecs = bakBucket[@"records"];
        if (![bakRecs isKindOfClass:NSArray.class] || curRecs.count != bakRecs.count) return YES;
        if (!curRecs.count) continue;
        NSMutableDictionary<NSString *, NSDictionary *> *bakByID = [NSMutableDictionary dictionaryWithCapacity:bakRecs.count];
        NSMutableArray<NSDictionary *> *bakIdless = [NSMutableArray array];
        for (NSDictionary *r in bakRecs) {
            if (![r isKindOfClass:NSDictionary.class]) return YES;
            NSString *rid = [r[@"id"] isKindOfClass:NSString.class] ? r[@"id"] : nil;
            if (rid.length) {
                if (bakByID[rid]) return YES;
                bakByID[rid] = r;
            } else {
                [bakIdless addObject:r];
            }
        }
        for (NSDictionary *r in curRecs) {
            if (![r isKindOfClass:NSDictionary.class]) return YES;
            NSString *rid = [r[@"id"] isKindOfClass:NSString.class] ? r[@"id"] : nil;
            if (rid.length) {
                NSDictionary *bakRec = bakByID[rid];
                if (!bakRec || !WXRecordAccountingEquivalent(r, bakRec)) return YES;
                [bakByID removeObjectForKey:rid];
            } else {
                NSUInteger found = NSNotFound;
                for (NSUInteger idx = 0; idx < bakIdless.count; idx++) {
                    if (WXRecordAccountingEquivalent(r, bakIdless[idx])) { found = idx; break; }
                }
                if (found == NSNotFound) return YES;
                [bakIdless removeObjectAtIndex:found];
            }
        }
        if (bakByID.count || bakIdless.count) return YES;
    }
    return NO;
}

static BOOL WXFreightIsEmpty(NSDictionary *freight) {
    if (![freight isKindOfClass:NSDictionary.class]) return YES;
    if ([freight[@"operations"] count] > 0 || [freight[@"batches"] count] > 0) return NO;
    NSDictionary *accounts = [freight[@"accounts"] isKindOfClass:NSDictionary.class] ? freight[@"accounts"] : @{};
    for (NSString *cust in accounts) {
        NSDictionary *acct = accounts[cust];
        if ([acct[@"lots"] count] > 0 || [acct[@"ledger"] count] > 0) return NO;
    }
    return YES;
}

static NSArray<NSDictionary *> *WXNonExpireFreightEntries(NSArray *entries) {
    if (![entries isKindOfClass:NSArray.class]) return @[];
    NSMutableArray<NSDictionary *> *filtered = [NSMutableArray arrayWithCapacity:entries.count];
    for (NSDictionary *entry in entries) {
        if ([entry isKindOfClass:NSDictionary.class] && ![entry[@"kind"] isEqual:@"expire"]) {
            [filtered addObject:entry];
        }
    }
    return filtered;
}

static BOOL WXFreightHasPostBackupMutations(NSDictionary *currentFreight, NSDictionary *packageFreight) {
    NSDictionary *cur = currentFreight ?: @{@"accounts":@{}, @"operations":@{}};
    NSDictionary *pkg = packageFreight ?: @{@"accounts":@{}, @"operations":@{}};
    NSDictionary *curOps = [cur[@"operations"] isKindOfClass:NSDictionary.class] ? cur[@"operations"] : @{};
    NSDictionary *pkgOps = [pkg[@"operations"] isKindOfClass:NSDictionary.class] ? pkg[@"operations"] : @{};
    if (![curOps isEqual:pkgOps]) return YES;
    NSDictionary *curBatches = [cur[@"batches"] isKindOfClass:NSDictionary.class] ? cur[@"batches"] : @{};
    NSDictionary *pkgBatches = [pkg[@"batches"] isKindOfClass:NSDictionary.class] ? pkg[@"batches"] : @{};
    if (![curBatches isEqual:pkgBatches]) return YES;
    NSDictionary *curAccounts = [cur[@"accounts"] isKindOfClass:NSDictionary.class] ? cur[@"accounts"] : @{};
    NSDictionary *pkgAccounts = [pkg[@"accounts"] isKindOfClass:NSDictionary.class] ? pkg[@"accounts"] : @{};
    NSMutableSet<NSString *> *allCustomers = [NSMutableSet setWithArray:curAccounts.allKeys];
    [allCustomers addObjectsFromArray:pkgAccounts.allKeys];
    for (NSString *cust in allCustomers) {
        NSArray *curEntries = WXNonExpireFreightEntries(curAccounts[cust][@"ledger"]);
        NSArray *pkgEntries = WXNonExpireFreightEntries(pkgAccounts[cust][@"ledger"]);
        if (![curEntries isEqualToArray:pkgEntries]) return YES;
    }
    return NO;
}

static NSDictionary *WXBackupFields(NSString *strings, NSString *numbers, NSString *dates) {
    NSMutableDictionary *fields = [NSMutableDictionary dictionary];
    for (NSString *key in [strings componentsSeparatedByString:@" "]) if (key.length) fields[key] = NSString.class;
    for (NSString *key in [numbers componentsSeparatedByString:@" "]) if (key.length) fields[key] = NSNumber.class;
    for (NSString *key in [dates componentsSeparatedByString:@" "]) if (key.length) fields[key] = NSDate.class;
    return fields;
}

static NSDictionary *WXPortableRepurchaseData(NSDictionary *store) {
    NSMutableDictionary *portable = [store mutableCopy];
    [portable removeObjectsForKeys:@[@"ai", @"aiCache", @"aiDraftCache"]];
    return portable;
}

static BOOL WXValidateBackupModule(NSString *name, NSDictionary *value) {
    if ([name isEqualToString:@"ledger"]) {
        NSDictionary *record = WXBackupFields(@"id date kind note raw cloudRep order_id", @"delta meters stamp reversed reversedAt fromCloud referralCount referralRate", @"");
        NSMutableDictionary *bucket = [WXBackupFields(@"alias claimCode memberLinkToken memberShortLink", @"points meters redemptionCount referralCount claimCodeExpiresAt claimCodeUsed memberLinkCreatedAt queryAllowed archivedLastPurchaseStamp historyChecked", @"") mutableCopy];
        bucket[@"shipping"] = @{@"*":NSString.class};
        bucket[@"tags"] = @[NSString.class];
        bucket[@"records"] = @[record];
        return WXBackupMatches(value, @{@"*":bucket}, 0);
    }
    if ([name isEqualToString:@"freight"]) {
        NSMutableDictionary *entry = [WXBackupFields(@"id customer kind source note batch", @"cents before after", @"date expiresAt grantedAt") mutableCopy];
        entry[@"allocations"] = @[WXBackupFields(@"lot", @"cents", @"grantedAt expiresAt")];
        NSDictionary *lot = WXBackupFields(@"id", @"remaining", @"grantedAt expiresAt");
        NSMutableDictionary *batch = [WXBackupFields(@"kind note", @"perCustomer total success skipped failed partial zeroBalance", @"date expiresAt") mutableCopy];
        batch[@"customers"] = @[NSString.class];
        batch[@"affectedCustomers"] = @[NSString.class];
        BOOL valid = WXBackupMatches(value, @{@"accounts":@{@"*":@{@"lots":@[lot], @"ledger":@[entry]}},
            @"operations":@{@"*":entry}, @"batches":@{@"*":batch}}, 0);
        if (!valid || !value[@"accounts"] || !value[@"operations"]) return NO;
        for (NSDictionary *account in [value[@"accounts"] allValues]) {
            if (!account[@"lots"] || !account[@"ledger"]) return NO;
            NSInteger total = 0;
            for (NSDictionary *item in account[@"lots"]) {
                NSInteger remaining = [item[@"remaining"] integerValue];
                if (!item[@"id"] || !item[@"grantedAt"] || !item[@"remaining"] || remaining < 0 || remaining > NSIntegerMax - total) return NO;
                total += remaining;
            }
        }
        return YES;
    }
    if ([name isEqualToString:@"settings"]) {
        NSMutableDictionary *fields = [WXBackupFields(@"prefix aliasCommand settingsCommand noticeTemplate subNoticeTemplate salutationFallback noticeRankTitle activeTemplateName topTierNotice upgradeReminderTemplate upgradeBenefitTemplate memberLinkTemplate", @"floatingBallEnabled swallowCommand interceptBeforeSend verifiedInputReactive showReceipt writeCSV duplicateConfirm duplicateWindowSeconds testMode autoFillNotice clearCommandInput salutationOptions salutationMode showRankInNotice showUpgradeReminder showMemberLinkInNotice repurchaseEnabled repurchaseDays schemaVersion noticeUseBlocks referralPointsPerPerson showReferralCountInNotice showFreightBalanceInNotice showFreightExpiryInNotice alwaysShowShippingBanner autoSyncIntervalMinutes autoResyncIntervalHours blockSpacing", @"") mutableCopy];
        for (NSString *key in @[@"addKeywords", @"subKeywords", @"queryCommands", @"exportCommands", @"quickNotes", @"customerTags", @"sectionOrder"]) fields[key] = @[NSString.class];
        fields[@"levels"] = @[WXBackupFields(@"name benefit upgradeBenefit monthlyBenefit", @"min", @"")];
        for (NSString *key in @[@"noticeFieldTitles", @"memberNoticeTemplates"]) fields[key] = @{@"*":NSString.class};
        fields[@"protectedActions"] = @{@"*":NSNumber.class};
        NSDictionary *block = WXBackupFields(@"id name title key type kind field text value template label content url link", @"enabled order show", @"");
        for (NSString *key in @[@"customBlocks", @"noticeBlocks", @"subNoticeBlocks"]) fields[key] = @[block];
        fields[@"noticeTemplates"] = @[WXBackupFields(@"name addText subText", @"", @"")];
        return WXBackupMatches(value, fields, 0);
    }
    return WXBackupMatches(value, @{
        @"settings":@{@"*":NSNumber.class}, @"monthlyPromoHook":NSString.class, @"aiPromptRequirement":NSString.class,
        @"aiWebSites":@[WXBackupFields(@"name url tag", @"", @"")], @"defaultAiWebSiteIndex":NSNumber.class,
        @"customerTags":@{@"*":NSString.class}, @"overrides":@{@"*":WXBackupFields(@"muteUntil", @"cycle", @"")}, @"names":@{@"*":NSString.class},
        @"followed":@{@"*":NSString.class}, @"nextFollowUp":@{@"*":NSString.class},
        @"history":@[WXBackupFields(@"wxid name stamp day result nextDay note", @"", @"")],
        @"customPersonas":@[WXBackupFields(@"name focus", @"", @"")], @"templates":@{@"*":@[NSString.class]},
        @"sceneTemplates":@{@"*":@[NSString.class]}, @"scriptUsage":@{@"*":NSNumber.class},
        @"draftRole":NSString.class, @"draftRoleFocus":NSString.class
    }, 0);
}

@implementation WXPointsStore

+ (instancetype)sharedStore {
    static WXPointsStore *inst;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        inst = [[self alloc] init];
        [WXRepCommon setLedgerReader:^NSDictionary *{ return [inst followUpLedger]; }
                             version:^NSUInteger{ return inst.ledgerRevision; }];
    });
    return inst;
}

- (instancetype)init {
    if (self = [super init]) {
        _lock = [NSRecursiveLock new];
        _db = [NSMutableDictionary dictionary];
        _ioQueue = dispatch_queue_create("com.25mao.wxpoints.io", DISPATCH_QUEUE_SERIAL);
        _flushPending = NO;
        BOOL recovered = [self recoverFileTransaction_unlocked];
        if (!recovered) atomic_store(&WXRecoveryBlocked, YES);
        [NSFileManager.defaultManager removeItemAtPath:[self restoreStagingPath] error:nil];
        // 升级前先做一次安全备份（在任何写入之前），核心数据永不因升级丢失
        if (recovered) [self ensureUpgradeSafety];
        if (recovered) [self load];
        // 进入后台 / 即将退出时强制落盘，防止异步写盘丢失最后一笔
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(appWillBackground:)
                                                     name:UIApplicationDidEnterBackgroundNotification
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(appWillTerminate:)
                                                     name:UIApplicationWillTerminateNotification
                                                   object:nil];
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)appWillBackground:(NSNotification *)n { [self flush]; }
- (void)appWillTerminate:(NSNotification *)n { [self flush]; }

/// 版本升级安全：检测到数据文件存在但引导版本低于当前版本时，先备份再写新标记。
/// 每天首次启动也会留一份当日备份，形成多重保护。
- (void)ensureUpgradeSafety {
    NSString *src = [self plistPath];
    BOOL exists = [[NSFileManager defaultManager] fileExistsAtPath:src];
    if (!exists) {
        // 无数据，直接写标记，避免下次误判
        [self writeBootstrapVersion];
        return;
    }
    NSDictionary *boot = [NSDictionary dictionaryWithContentsOfFile:[self bootstrapPath]];
    NSInteger bootVer = [boot[@"version"] integerValue];
    NSInteger curVer = kWXSettingsSchemaVersion;   // 用配置结构版本作为数据引导版本
    NSString *bootDay = boot[@"day"] ?: @"";

    NSDateFormatter *f = WXStoreDateFormatter(@"yyyyMMdd");
    NSString *today = [f stringFromDate:[NSDate date]];

    if (bootVer < curVer || ![bootDay isEqualToString:today]) {
        NSData *original = [NSData dataWithContentsOfFile:src];
        id parsed = original.length ? [NSPropertyListSerialization propertyListWithData:original
            options:NSPropertyListImmutable format:NULL error:NULL] : nil;
        if ([parsed isKindOfClass:[NSDictionary class]] && [self saveBackup_unlocked:original].length > 0) {
            [self writeBootstrapVersion];
        }
    }
}

- (NSString *)bootstrapPath {
    return [[self dataDirectory] stringByAppendingPathComponent:@"wxpoints_bootstrap.plist"];
}

- (void)writeBootstrapVersion {
    NSDateFormatter *f = WXStoreDateFormatter(@"yyyyMMdd");
    NSDictionary *d = @{ @"version":@(kWXSettingsSchemaVersion), @"day":[f stringFromDate:[NSDate date]] };
    [d writeToFile:[self bootstrapPath] atomically:YES];
}

#pragma mark - 路径

- (NSString *)dataDirectory {
    NSString *base = nil;
    if (kWXAppGroupID.length > 0) {
        NSURL *u = [[NSFileManager defaultManager]
                    containerURLForSecurityApplicationGroupIdentifier:kWXAppGroupID];
        if (u) base = u.path;
    }
    if (!base) base = NSHomeDirectory();
    NSString *dir = [base stringByAppendingPathComponent:@"Library/WeChatPoints"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir
                              withIntermediateDirectories:YES
                                               attributes:nil
                                                    error:nil];
    return dir;
}

- (NSString *)plistPath {
    return [[self dataDirectory] stringByAppendingPathComponent:kWXDataPlistName];
}

- (NSString *)csvPath {
    return [[self dataDirectory] stringByAppendingPathComponent:kWXDataCSVName];
}

- (NSString *)cloudSeenPath {
    return [[self dataDirectory] stringByAppendingPathComponent:@"wxpoints_cloud_seen.plist"];
}

- (NSString *)cloudCheckpointPath {
    return [[self dataDirectory] stringByAppendingPathComponent:@"wxpoints_cloud_checkpoint.plist"];
}

- (NSString *)transactionSyncPath {
    return [[self dataDirectory] stringByAppendingPathComponent:@"wxpoints_transaction_sync.plist"];
}

- (NSString *)clearBackupMarkerPath {
    return [[self dataDirectory] stringByAppendingPathComponent:@"wxpoints_clear_backup.plist"];
}

- (NSDictionary<NSString *, NSDictionary *> *)pendingTransactionSyncOperations {
    [_lock lock];
    NSString *path = [self transactionSyncPath];
    NSError *error = nil;
    NSData *data = [NSData dataWithContentsOfFile:path options:0 error:&error];
    BOOL missing = !data && [error.domain isEqualToString:NSCocoaErrorDomain] && error.code == NSFileReadNoSuchFileError;
    id decoded = data ? [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:nil] : nil;
    NSDictionary *pending = missing ? @{} : ([decoded isKindOfClass:NSDictionary.class] ? decoded : nil);
    for (NSString *key in pending) {
        id operation = pending[key];
        if (![operation isKindOfClass:NSDictionary.class] ||
            (![operation[@"record_id"] isEqual:key] &&
             !([operation[@"source_wxid"] isKindOfClass:NSString.class] && [operation[@"target_wxid"] isKindOfClass:NSString.class] &&
               [key isEqual:[@"merge:" stringByAppendingString:operation[@"source_wxid"]]]))) {
            pending = nil;
            break;
        }
    }
    [_lock unlock];
    return pending;
}

- (void)acknowledgeTransactionSyncOperation:(NSString *)operationID {
    if (!operationID.length) return;
    [_lock lock];
    NSMutableDictionary *pending = [[self pendingTransactionSyncOperations] mutableCopy];
    if (pending[operationID] && ![NSFileManager.defaultManager fileExistsAtPath:[self fileTransactionPath]]) {
        [pending removeObjectForKey:operationID];
        [pending writeToFile:[self transactionSyncPath] atomically:YES];
    }
    [_lock unlock];
}

- (NSMutableOrderedSet<NSString *> *)readCloudSeenIDs_unlocked {
    NSError *error = nil;
    NSData *data = [NSData dataWithContentsOfFile:[self cloudSeenPath] options:0 error:&error];
    BOOL missing = !data && [error.domain isEqualToString:NSCocoaErrorDomain] && error.code == NSFileReadNoSuchFileError;
    if (missing) {
        if (!_cloudSeenIDs) _cloudSeenIDs = [NSMutableOrderedSet orderedSet];
        return [_cloudSeenIDs mutableCopy];
    }
    if (!data) return nil;
    id saved = [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:nil];
    if (!WXBackupMatches(saved, @[NSString.class], 0)) return nil;
    NSMutableOrderedSet<NSString *> *diskSeen = [NSMutableOrderedSet orderedSetWithArray:saved];
    if (_cloudSeenIDs) [diskSeen unionOrderedSet:_cloudSeenIDs];
    _cloudSeenIDs = diskSeen;
    return [diskSeen mutableCopy];
}

- (NSMutableOrderedSet<NSString *> *)cloudSeenIDs_unlocked {
    if (!_cloudSeenIDs) {
        return [self readCloudSeenIDs_unlocked];
    }
    return _cloudSeenIDs;
}


/// 合并映射单独存文件，不放 _db，避免污染客户列表/排名/导出
- (NSString *)mergedMapPath {
    return [[self dataDirectory] stringByAppendingPathComponent:@"wxpoints_merged.plist"];
}

- (NSMutableDictionary *)mergedMap_unlocked {
    if (!_mergedMap) {
        NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:[self mergedMapPath]];
        _mergedMap = [d mutableCopy] ?: [NSMutableDictionary dictionary];
    }
    return _mergedMap;
}

#pragma mark - 读写

- (NSDictionary *)followUpLedger {
    [_lock lock];
    if (!_cachedFollowUpLedger) {
        _cachedFollowUpLedger = CFBridgingRelease(CFPropertyListCreateDeepCopy(NULL,
            (__bridge CFPropertyListRef)_db, kCFPropertyListImmutable));
    }
    NSDictionary *snapshot = _cachedFollowUpLedger;
    [_lock unlock];
    return snapshot ?: @{};
}

- (void)ledgerChanged_unlocked {
    _cachedFollowUpLedger = nil;
    self.ledgerRevision++;
}

- (void)load {
    [_lock lock];
    [self ledgerChanged_unlocked];
    NSError *readError = nil;
    NSData *data = [NSData dataWithContentsOfFile:[self plistPath] options:0 error:&readError];
    if (!data && !([readError.domain isEqual:NSCocoaErrorDomain] && readError.code == NSFileReadNoSuchFileError)) {
        atomic_store(&WXRecoveryBlocked, YES); // Protected data unavailable: never replace the ledger with an empty file.
        [_lock unlock];
        return;
    }
    if (data) {
        NSDictionary *d = [NSPropertyListSerialization propertyListWithData:data
                                                                    options:NSPropertyListMutableContainers
                                                                     format:NULL
                                                                      error:nil];
        if ([d isKindOfClass:[NSDictionary class]]) {
            [_db setDictionary:d];
        } else {
            NSLog(@"[WeChatPoints] plist parse failed");
            if ([WXSyncService.sharedService hasRepKey] || self.cloudCheckpoints.count || [self cloudSeenIDs_unlocked].count) {
                atomic_store(&WXRecoveryBlocked, YES);
                [_lock unlock];
                return;
            }
            for (NSString *bakName in [self backupFiles]) {
                NSString *bakPath = [[self backupDirectory] stringByAppendingPathComponent:bakName];
                NSData *bak = [NSData dataWithContentsOfFile:bakPath];
                if (bak.length == 0) continue;
                id bakParsed = [NSPropertyListSerialization propertyListWithData:bak options:NSPropertyListMutableContainers format:NULL error:nil];
                if (![bakParsed isKindOfClass:[NSDictionary class]]) continue;
                NSDictionary *ledger = [bakParsed[@"schema"] isEqual:@"wxpoints.backup.v2"] ? bakParsed[@"ledger"] : bakParsed;
                if (WXValidateBackupModule(@"ledger", ledger)) {
                    NSData *fence = WXStorePlist(@{@"unverifiedRestore":@0});
                    if (![fence writeToFile:[self cloudCheckpointPath] options:NSDataWritingAtomic error:nil]) break;
                    [_db setDictionary:ledger];
                    if ([bakParsed[@"schema"] isEqual:@"wxpoints.backup.v2"] && [bakParsed[@"aliases"] isKindOfClass:[NSDictionary class]]) {
                        _mergedMap = [bakParsed[@"aliases"] mutableCopy];
                        [_mergedMap writeToFile:[self mergedMapPath] atomically:YES];
                    }
                    [self writeDatabase_unlockedWithNotification:NO];
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                        UIViewController *vc = [WXUIHelper topViewController];
                        if (vc) {
                            UIAlertController *a = [WXMemberUI alertControllerWithTitle:@"账本已从备份恢复"
                                message:[NSString stringWithFormat:@"检测到主账本文件损坏，已自动从备份 %@ 恢复。", bakName]
                                preferredStyle:UIAlertControllerStyleAlert];
                            [a addAction:[UIAlertAction actionWithTitle:@"知道了" style:UIAlertActionStyleDefault handler:nil]];
                            [vc presentViewController:a animated:YES completion:nil];
                        }
                    });
                    break;
                }
            }
        }
    }
    [_lock unlock];
}

/// 同步落盘（导出/进入后台/手动调用时用，保证完成时数据已写盘）
- (void)flush {
    [_lock lock];
    if (self.dirty || ![[NSFileManager defaultManager] fileExistsAtPath:[self plistPath]]) {
        [self writeDatabase_unlockedWithNotification:self.dirty];
    }
    [_lock unlock];
}

/// 记账热路径用的"合并写盘"：只在内存改数据，实际写盘合并到后台串行队列，
/// 300ms 内的多笔记账只写一次盘。避免客户/流水多时每次记账都全量序列化阻塞主线程。
- (void)flushAsyncDebounced_unlocked {
    [self ledgerChanged_unlocked];
    self.dirty = YES;
    if (self.flushPending) return;
    self.flushPending = YES;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)),
                   self.ioQueue, ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        [_lock lock];
        self.flushPending = NO;
        BOOL ok = YES;
        if (self.dirty) ok = [self flush_unlocked];
        if (!ok) {
            // H-2 收尾：延迟写盘失败时重试一次；仍失败则保持 dirty（下次
            // flush/进入后台时再写），并通知 UI 弹窗。备注/标签/查询权限
            // 在内存里已改、界面之前已显示“已保存”，绝不能静默丢掉。
            [_lock unlock];
            __weak typeof(self) weakSelf2 = self;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)),
                           self.ioQueue, ^{
                __strong typeof(weakSelf2) strongSelf = weakSelf2;
                if (!strongSelf) return;
                [strongSelf.lock lock];
                BOOL retryOk = [strongSelf flush_unlocked];
                [strongSelf.lock unlock];
                if (!retryOk) {
                    NSLog(@"[WeChatPoints] delayed save failed after retry, data still dirty");
                    dispatch_async(dispatch_get_main_queue(), ^{
                        [[NSNotificationCenter defaultCenter]
                         postNotificationName:WXMemberDelayedSaveFailedNotification object:nil];
                    });
                }
            });
            return;
        }
        [_lock unlock];
    });
}

#pragma mark - 业务

- (NSMutableDictionary *)bucketForWxid:(NSString *)wxid create:(BOOL)create {
    if (wxid.length == 0) return nil;
    NSMutableDictionary *b = _db[wxid];
    if (!b && create) {
        b = [NSMutableDictionary dictionaryWithObjectsAndKeys:
             @(0), @"points", @[], @"records", nil];
        _db[wxid] = b;
    }
    return b;
}

- (NSString *)nowString {
    NSDateFormatter *f = WXStoreDateFormatter(@"yyyy-MM-dd HH:mm:ss");
    return [f stringFromDate:[NSDate date]];
}

- (BOOL)addDelta:(NSInteger)delta forWxid:(NSString *)wxid note:(NSString *)note raw:(NSString *)raw {
    return [self addDelta:delta meters:0 forWxid:wxid note:note raw:raw];
}

- (BOOL)addDelta:(NSInteger)delta meters:(NSInteger)meters forWxid:(NSString *)wxid note:(NSString *)note raw:(NSString *)raw {
    NSString *kind = meters > 0 ? WXMemberPurchaseKind : (meters < 0 ? WXMemberReturnKind :
        (delta < 0 ? WXMemberDebitKind : WXMemberCreditKind));
    return [self addDelta:delta meters:meters forWxid:wxid note:note raw:raw kind:kind error:nil];
}

- (BOOL)addDelta:(NSInteger)delta meters:(NSInteger)meters forWxid:(NSString *)wxid
            note:(NSString *)note raw:(NSString *)raw kind:(NSString *)kind error:(NSError **)error {
    return [self addDelta:delta meters:meters forWxid:wxid note:note raw:raw kind:kind effectiveDate:nil error:error];
}

- (BOOL)addDelta:(NSInteger)delta meters:(NSInteger)meters forWxid:(NSString *)wxid
            note:(NSString *)note raw:(NSString *)raw kind:(NSString *)kind
   effectiveDate:(NSDate *)effectiveDate error:(NSError **)error {
    return [self addDelta:delta meters:meters forWxid:wxid note:note raw:raw kind:kind effectiveDate:effectiveDate
        referralCount:0 referralRate:0 error:error];
}

- (BOOL)addDelta:(NSInteger)delta meters:(NSInteger)meters forWxid:(NSString *)wxid
            note:(NSString *)note raw:(NSString *)raw kind:(NSString *)kind effectiveDate:(NSDate *)effectiveDate
   referralCount:(NSUInteger)count referralRate:(NSUInteger)rate error:(NSError **)error {
    return [self addDelta:delta meters:meters forWxid:wxid note:note raw:raw kind:kind effectiveDate:effectiveDate
        referralCount:count referralRate:rate freightDebitCents:0 freightEntry:nil error:error];
}

- (NSDictionary *)addOrderMeters:(NSInteger)meters freightDebitCents:(NSInteger)cents
                          forWxid:(NSString *)wxid note:(NSString *)note error:(NSError **)error {
    NSDictionary *entry = nil;
    if (meters <= 0 || meters > WXMemberSyncAmountLimit || cents <= 0) {
        if (error) *error = WXStoreError(@"采购米数或运费抵扣金额无效。");
        return nil;
    }
    BOOL saved = [self addDelta:meters meters:meters forWxid:wxid note:note raw:@"quick_drawer"
        kind:WXMemberPurchaseKind effectiveDate:nil referralCount:0 referralRate:0
        freightDebitCents:cents freightEntry:&entry error:error];
    return saved ? entry : nil;
}

- (BOOL)addDelta:(NSInteger)delta meters:(NSInteger)meters forWxid:(NSString *)wxid
            note:(NSString *)note raw:(NSString *)raw kind:(NSString *)kind effectiveDate:(NSDate *)effectiveDate
   referralCount:(NSUInteger)count referralRate:(NSUInteger)rate freightDebitCents:(NSInteger)freightDebit
     freightEntry:(NSDictionary **)freightEntry error:(NSError **)error {
    BOOL referral = [kind isEqualToString:WXMemberReferralKind];
    if (referral && (count < 1 || count > 10 || rate < 1 || rate > 999999999 || delta != (NSInteger)(count * rate) || meters != 0)) {
        if (error) *error = [NSError errorWithDomain:@"WXMemberLedger" code:3
            userInfo:@{NSLocalizedDescriptionKey:@"推荐人数或奖励积分有误。"}];
        return NO;
    }
    if (effectiveDate && (![kind isEqualToString:WXMemberReturnKind] || meters >= 0 ||
        [effectiveDate compare:[NSDate date]] == NSOrderedDescending)) {
        if (error) *error = [NSError errorWithDomain:@"WXMemberLedger" code:2
            userInfo:@{NSLocalizedDescriptionKey:@"请检查实际退货日期。"}];
        return NO;
    }
    [_lock lock];
    wxid = [self resolvedWxidForWxid:wxid];
    NSMutableDictionary *previous = [_db[wxid ?: @""] mutableCopy];
    BOOL redemption = [kind isEqualToString:WXMemberRedemptionKind];
    if (redemption && (delta >= 0 || meters != 0 || [previous[@"points"] integerValue] + delta < 0)) {
        [_lock unlock];
        if (error) *error = [NSError errorWithDomain:@"WXMemberLedger" code:1
            userInfo:@{NSLocalizedDescriptionKey:@"积分余额不足，兑换未登记。"}];
        return NO;
    }
    if ([kind isEqualToString:WXMemberReturnKind] && (meters >= 0 || delta >= 0 ||
        -meters > MAX(0, [previous[@"meters"] integerValue]))) {
        [_lock unlock];
        if (error) *error = [NSError errorWithDomain:@"WXMemberLedger" code:4
            userInfo:@{NSLocalizedDescriptionKey:@"退货米数超过累计采购米数或不符合规则。"}];
        return NO;
    }
    if ([kind isEqualToString:WXMemberReturnKind]) {
        NSDictionary *orders = [WXOrderStore readStateAtPath:[self orderStatePath] error:nil];
        NSInteger protected = [WXOrderStore protectedMetersForCustomer:wxid state:orders];
        if (!orders || [previous[@"meters"] integerValue] - protected < -meters) {
            [_lock unlock];
            if (error) *error = WXOrderFailure(@"关联订单的米数请从历史订单退货。请选择原单后再提交。");
            return NO;
        }
    }
    NSMutableDictionary *b = [self bucketForWxid:wxid create:YES];
    if (!b) { [_lock unlock]; return NO; }
    NSString *existingAlias = [b[@"alias"] isKindOfClass:[NSString class]] ? b[@"alias"] : @"";
    if (existingAlias.length == 0 && ![wxid hasPrefix:@"__"] && [NSThread isMainThread]) {
        NSString *resolved = [WXContactHelper resolvedDisplayNameForWxid:wxid];
        if (resolved.length > 0 && ![resolved isEqualToString:wxid]) {
            b[@"alias"] = resolved;
        }
    }
    BOOL wasDirty = self.dirty;
    NSString *stamp = [self nowString];

    NSInteger cur = [b[@"points"] integerValue] + delta;
    b[@"points"] = @(cur);

    NSInteger curMeters = [b[@"meters"] integerValue] + meters;
    b[@"meters"] = @(curMeters);
    if (redemption) b[@"redemptionCount"] = @([b[@"redemptionCount"] unsignedIntegerValue] + 1);

    if (referral) b[@"referralCount"] = @([b[@"referralCount"] unsignedIntegerValue] + count);
    NSString *recordID = [NSUUID UUID].UUIDString;
    NSMutableArray *recs = [b[@"records"] mutableCopy] ?: [NSMutableArray array];
    [recs insertObject:@{ @"date":stamp, @"delta":@(delta), @"id":recordID,
                          @"referralCount":@(count), @"referralRate":@(rate),
                          @"meters":@(meters),
                          @"kind":kind ?: WXMemberCreditKind,
                          @"stamp":@([(effectiveDate ?: [NSDate date]) timeIntervalSince1970]),
                          @"note":note ?: @"", @"raw":raw ?: @"" } atIndex:0];
    // 最多留 500 条，避免 plist 无限膨胀；溢出部分先归档，归档失败则保留、不丢数据
    if (recs.count > 500 && freightDebit == 0) {
        NSArray *overflow = [recs subarrayWithRange:NSMakeRange(500, recs.count - 500)];
        if ([self archiveOverflowRecords:overflow forWxid:wxid]) {
            double archivedMax = [b[@"archivedLastPurchaseStamp"] doubleValue];
            for (NSDictionary *ov in overflow) {
                if (![ov isKindOfClass:[NSDictionary class]]) continue;
                NSString *ovKind = ov[@"kind"] ?: ([ov[@"meters"] integerValue] > 0 ? WXMemberPurchaseKind : @"");
                BOOL isPurchase = [ovKind isEqualToString:WXMemberPurchaseKind] || [ovKind isEqualToString:@"order"];
                if (isPurchase && ![ov[@"reversed"] boolValue] && [ov[@"meters"] integerValue] > 0) {
                    double s = [ov[@"stamp"] doubleValue];
                    if (s > archivedMax) archivedMax = s;
                }
            }
            if (archivedMax > 0) b[@"archivedLastPurchaseStamp"] = @(archivedMax);
            [recs removeObjectsInRange:NSMakeRange(500, recs.count - 500)];
        } else {
            [self appendOpLog_unlocked:@"流水归档失败"
                                detail:[NSString stringWithFormat:@"%@ 有 %lu 条旧流水未能归档，已保留在账本中（未删除）",
                                        wxid, (unsigned long)overflow.count]];
        }
    }
    b[@"records"] = recs;

    BOOL saved;
    if (freightDebit > 0) {
        WXFreightStore *freight = WXFreightStore.shared;
        NSData *data = WXStorePlist(_db);
        NSString *path = [self plistPath];
        NSString *outgoingPath = [self transactionSyncPath];
        NSMutableDictionary *pending = [[self pendingTransactionSyncOperations] mutableCopy];
        pending[recordID] = @{@"record_id":recordID, @"wxid":wxid, @"delta":@(delta), @"meters":@(meters),
            @"kind":kind, @"note":note ?: @"", @"stamp":@([NSDate.date timeIntervalSince1970])};
        NSData *outgoing = WXStorePlist(pending);
        __block NSDictionary *entry;
        __block NSString *freightError;
        @synchronized (freight) {
            saved = data && outgoing && [self commitFiles_unlocked:@[path, [freight storeFilePath], outgoingPath] preferences:@[] apply:^BOOL{
                NSDictionary *result = [freight applyOrderDebitCents:freightDebit customer:wxid
                    note:note.length ? [NSString stringWithFormat:@"下单抵扣(%@)", note] : @"下单顺手抵扣"
                    operation:recordID at:NSDate.date];
                entry = result[@"entry"];
                freightError = result[@"error"];
                return entry && [data writeToFile:path options:NSDataWritingAtomic error:nil] &&
                    [outgoing writeToFile:outgoingPath options:NSDataWritingAtomic error:nil];
            } error:error];
        }
        if (saved) {
            if (freightEntry) *freightEntry = entry;
            self.dirty = NO;
            [self ledgerChanged_unlocked];
            [self publishLedgerChange_unlocked];
            [freight notifyDidChange];
        } else if (freightError && error && ![NSFileManager.defaultManager fileExistsAtPath:[self fileTransactionPath]]) {
            *error = WXStoreError(freightError);
        }
    } else saved = [self writeDatabase_unlockedWithNotification:YES];
    if (!saved) {
        if (previous) _db[wxid] = previous; else [_db removeObjectForKey:wxid];
        self.dirty = wasDirty;
        [_lock unlock];
        return NO;
    }
    if ([WXSettings shared].writeCSV &&
        ![self appendCSV_unlockedDate:stamp
                                 wxid:wxid
                                alias:b[@"alias"] ?: @""
                                delta:delta
                               meters:meters
                                 note:note ?: @""
                                  raw:raw ?: @""]) {
        [self appendOpLog_unlocked:@"CSV 追加失败"
                            detail:[NSString stringWithFormat:@"%@ 的记账流水未能写入 CSV，账本本身已保存", wxid]];
    }
    NSString *shortId = wxid.length > 8 ? [wxid substringFromIndex:wxid.length - 8] : wxid;
    [self appendOpLog_unlocked:@"记账"
                       detail:[NSString stringWithFormat:@"%@  %+ld分  %+ld米  %@",
                                shortId, (long)delta, (long)meters, note ?: @""]];
    NSString *syncWxid = [wxid copy];
    NSString *syncKind = kind ?: WXMemberCreditKind;
    NSTimeInterval syncStamp = [(effectiveDate ?: [NSDate date]) timeIntervalSince1970];
    [_lock unlock];
    // 同步（在主线程异步组装客户资料并入队，彻底避免后台线程持业务队列时反向 dispatch_sync 主线程造成 AB-BA 死锁）。
    NSString *syncNote = [(note ?: @"") copy];
    dispatch_async(dispatch_get_main_queue(), ^{
        NSDictionary *syncEvent = [self syncEventDictionaryWithRecordID:recordID wxid:syncWxid
            delta:delta meters:meters kind:syncKind note:syncNote stamp:syncStamp];
        [[WXSyncService sharedService] pushEvents:@[syncEvent] completion:nil];
    });
    return YES;
}

- (NSUInteger)referralCountForWxid:(NSString *)wxid {
    [_lock lock];
    NSUInteger count = [_db[[self resolvedWxidForWxid:wxid] ?: @""][@"referralCount"] unsignedIntegerValue];
    [_lock unlock];
    return count;
}

- (NSInteger)referralPointsForWxid:(NSString *)wxid {
    [_lock lock];
    wxid = [self resolvedWxidForWxid:wxid];
    NSInteger total = 0;
    for (NSDictionary *r in (_db[wxid][@"records"] ?: @[])) {
        if ([r[@"reversed"] boolValue]) continue;
        if (![r[@"kind"] isEqualToString:WXMemberReferralKind]) continue;
        total += [r[@"delta"] integerValue];
    }
    [_lock unlock];
    return total;
}

- (BOOL)reverseRecord:(NSString *)recordID forWxid:(NSString *)wxid error:(NSError **)error {
    if (!recordID.length) return NO;
    [_lock lock];
    wxid = [self resolvedWxidForWxid:wxid];
    NSMutableDictionary *bucket = _db[wxid ?: @""];
    NSMutableArray *records = [bucket[@"records"] mutableCopy];
    NSUInteger index = [records indexOfObjectPassingTest:^BOOL(NSDictionary *entry, NSUInteger i, BOOL *stop) {
        return [entry[@"id"] isEqualToString:recordID];
    }];
    if (!records || index == NSNotFound || [records[index][@"reversed"] boolValue]) {
        [_lock unlock];
        return NO;
    }
    if (records[index][@"order_id"]) {
        [_lock unlock];
        if (error) *error = WXOrderFailure(@"请在客户档案的历史订单中退货或改单。");
        return NO;
    }
    if ([records[index][@"fromCloud"] boolValue]) {
        [_lock unlock];
        if (error) *error = [NSError errorWithDomain:@"WXMemberLedger" code:6
            userInfo:@{NSLocalizedDescriptionKey:@"商城兑换、月榜/荣誉奖励及后台调账由云端维护，不可在手机端本地撤销。"}];
        return NO;
    }
    NSMutableDictionary *entry = [records[index] mutableCopy];
    NSInteger delta = [entry[@"delta"] integerValue], meters = [entry[@"meters"] integerValue];
    NSInteger adjustedMeters = [bucket[@"meters"] integerValue] - meters;
    NSDictionary *orders = meters > 0 ? [WXOrderStore readStateAtPath:[self orderStatePath] error:nil] : nil;
    NSInteger protected = [WXOrderStore protectedMetersForCustomer:wxid state:orders];
    if (meters > 0 && (!orders || adjustedMeters < protected)) {
        [_lock unlock];
        if (error) *error = [NSError errorWithDomain:@"WXMemberLedger" code:5
            userInfo:@{NSLocalizedDescriptionKey:@"请先撤销相关退货，再撤销这笔采购。"}];
        return NO;
    }
    NSDictionary *previous = [bucket copy];
    BOOL wasDirty = self.dirty;
    NSTimeInterval reversedTs = [[NSDate date] timeIntervalSince1970];
    entry[@"reversed"] = @YES;
    entry[@"reversedAt"] = @(reversedTs);
    records[index] = entry;
    bucket[@"records"] = records;
    bucket[@"points"] = @([bucket[@"points"] integerValue] - delta);
    bucket[@"meters"] = @(adjustedMeters);
    if ([entry[@"kind"] isEqualToString:WXMemberRedemptionKind])
        bucket[@"redemptionCount"] = @(MAX(0, [bucket[@"redemptionCount"] integerValue] - 1));
    bucket[@"referralCount"] = @(MAX(0, [bucket[@"referralCount"] integerValue] - [entry[@"referralCount"] integerValue]));
    if (![self writeDatabase_unlockedWithNotification:YES]) {
        _db[wxid] = [previous mutableCopy];
        self.dirty = wasDirty;
        [_lock unlock];
        return NO;
    }
    NSString *date = [self nowString];
    NSString *note = [NSString stringWithFormat:@"撤销%@流水（%@）", entry[@"date"], recordID];
    if ([WXSettings shared].writeCSV &&
        ![self appendCSV_unlockedDate:date wxid:wxid alias:bucket[@"alias"] ?: @"" delta:-delta meters:-meters note:note raw:@""]) {
        [self appendOpLog_unlocked:@"CSV 追加失败"
                            detail:[NSString stringWithFormat:@"%@ 的撤销流水未能写入 CSV，账本本身已保存", wxid]];
    }
    [self appendOpLog_unlocked:@"撤销记账" detail:note];
    NSString *syncWxid = [wxid copy];
    [_lock unlock];
    // 同步：在主线程异步组装客户资料并入队，避免非主线程调用时反向 dispatch_sync 主线程死锁。
    NSString *syncRid = [recordID copy];
    NSString *syncNote = [(note ?: @"") copy];
    dispatch_async(dispatch_get_main_queue(), ^{
        NSDictionary *syncEvent = [self syncEventDictionaryWithRecordID:syncRid wxid:syncWxid
            delta:-delta meters:-meters kind:@"reverse" note:syncNote stamp:reversedTs];
        [[WXSyncService sharedService] pushEvents:@[syncEvent] completion:nil];
    });
    return YES;
}

- (NSUInteger)redemptionCountForWxid:(NSString *)wxid {
    [_lock lock];
    NSUInteger count = [_db[[self resolvedWxidForWxid:wxid] ?: @""][@"redemptionCount"] unsignedIntegerValue];
    [_lock unlock];
    return count;
}

+ (NSString *)shippingProvinceFromAddress:(NSString *)address {
    NSArray<NSString *> *regions = @[@"北京市", @"天津市", @"上海市", @"重庆市", @"河北省", @"山西省", @"辽宁省",
        @"吉林省", @"黑龙江省", @"江苏省", @"浙江省", @"安徽省", @"福建省", @"江西省", @"山东省", @"河南省",
        @"湖北省", @"湖南省", @"广东省", @"海南省", @"四川省", @"贵州省", @"云南省", @"陕西省", @"甘肃省",
        @"青海省", @"台湾省", @"内蒙古自治区", @"广西壮族自治区", @"西藏自治区", @"宁夏回族自治区",
        @"新疆维吾尔自治区", @"香港特别行政区", @"澳门特别行政区"];
    NSArray<NSString *> *shortRegions = @[@"内蒙古", @"广西", @"西藏", @"宁夏", @"新疆", @"香港", @"澳门"];
    NSString *clean = [address stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if ([clean hasPrefix:@"中国"]) {
        clean = [[clean substringFromIndex:2] stringByTrimmingCharactersInSet:
            [NSCharacterSet characterSetWithCharactersInString:@" \t\r\n，,、"]];
    }
    for (NSUInteger index = 0; index < regions.count; index++) {
        NSString *region = regions[index];
        NSString *shortName = index < regions.count - shortRegions.count ? [region substringToIndex:region.length - 1]
            : shortRegions[index - (regions.count - shortRegions.count)];
        if ([clean hasPrefix:region] || [clean hasPrefix:shortName]) return shortName;
    }
    return @"";
}

- (NSDictionary<NSString *, NSString *> *)shippingForWxid:(NSString *)wxid {
    [_lock lock];
    NSDictionary *shipping = [_db[[self resolvedWxidForWxid:wxid] ?: @""][@"shipping"] copy];
    [_lock unlock];
    return [shipping isKindOfClass:[NSDictionary class]] ? shipping : @{};
}

- (BOOL)updateShipping:(NSDictionary<NSString *, NSString *> *)fields forWxid:(NSString *)wxid {
    if (!wxid.length) return NO;
    [_lock lock];
    NSString *resolvedWxid = [self resolvedWxidForWxid:wxid] ?: @"";
    if (!resolvedWxid.length) { [_lock unlock]; return NO; }
    BOOL createdBucket = (_db[resolvedWxid] == nil);
    NSMutableDictionary *bucket = [self bucketForWxid:resolvedWxid create:YES];
    if (!bucket) { [_lock unlock]; return NO; }
    NSDictionary *previous = bucket[@"shipping"];
    NSMutableDictionary *shipping = [[self shippingForWxid:resolvedWxid] mutableCopy];
    for (NSString *key in @[@"recipient", @"phone", @"address", @"province", @"city", @"method", @"express", @"logistics"]) {
        NSString *value = fields[key];
        if (!value) continue;
        value = [value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if ([key isEqualToString:@"province"]) value = [WXPointsStore shippingProvinceFromAddress:value];
        if ([key isEqualToString:@"method"] && ![@[@"快递", @"物流"] containsObject:value]) value = @"";
        shipping[key] = value;
    }
    if (fields[@"address"] && ![fields[@"city"] length]) {
        NSString *parsedCity = [WXPointsStore cityFromAddress:shipping[@"address"] ?: @""];
        if (parsedCity.length > 0) shipping[@"city"] = parsedCity;
    }
    bucket[@"shipping"] = [shipping copy];
    BOOL saved = [self writeDatabase_unlockedWithNotification:createdBucket];
    if (!saved) {
        if (createdBucket) [_db removeObjectForKey:resolvedWxid];
        else if (previous) bucket[@"shipping"] = previous;
        else [bucket removeObjectForKey:@"shipping"];
        [_lock unlock];
        return NO;
    }
    // 粘贴或修改收货地址保存成功后，若客户已有本地流水，借最新一条本地记录把省市资料同步到后端
    // （后端按 (record_id, kind) 去重不重复记账，但会更新 customers.province / city）。
    NSString *latestRid = nil, *latestKind = nil, *latestNote = nil;
    NSInteger latestDelta = 0, latestMeters = 0;
    NSTimeInterval latestStamp = 0;
    NSString *provNow = [self provinceForWxid:resolvedWxid];
    NSString *cityNow = [self cityForWxid:resolvedWxid];
    if (provNow.length > 0 || cityNow.length > 0) {
        NSArray *recs = bucket[@"records"];
        if ([recs isKindOfClass:[NSArray class]]) {
            for (NSDictionary *rec in recs) {
                if (![rec isKindOfClass:[NSDictionary class]] || [rec[@"reversed"] boolValue] || [rec[@"fromCloud"] boolValue]) continue;
                NSString *rid = rec[@"id"];
                if (![rid isKindOfClass:[NSString class]] || rid.length == 0) continue;
                latestRid = [rid copy];
                latestDelta = [rec[@"delta"] integerValue];
                latestMeters = [rec[@"meters"] integerValue];
                latestKind = [rec[@"kind"] isKindOfClass:[NSString class]] ? rec[@"kind"] : WXMemberCreditKind;
                latestNote = [rec[@"note"] isKindOfClass:[NSString class]] ? rec[@"note"] : @"";
                latestStamp = [rec[@"stamp"] doubleValue] > 0 ? [rec[@"stamp"] doubleValue] : [[NSDate date] timeIntervalSince1970];
                break;
            }
        }
    }
    [_lock unlock];
    if (latestRid.length > 0) {
        dispatch_async(dispatch_get_main_queue(), ^{
            NSDictionary *profileEvent = [self syncEventDictionaryWithRecordID:latestRid wxid:resolvedWxid
                delta:latestDelta meters:latestMeters kind:latestKind note:latestNote stamp:latestStamp];
            [[WXSyncService sharedService] pushEvents:@[profileEvent] completion:nil];
        });
    }
    return YES;
}

- (void)setAlias:(NSString *)alias forWxid:(NSString *)wxid {
    if (wxid.length == 0) return;
    NSString *latestRid = nil, *latestKind = nil, *latestNote = nil, *resolvedWxid = nil;
    NSInteger latestDelta = 0, latestMeters = 0;
    NSTimeInterval latestStamp = 0;
    [_lock lock];
    resolvedWxid = [self resolvedWxidForWxid:wxid];
    NSMutableDictionary *b = [self bucketForWxid:resolvedWxid create:YES];
    if (b) {
        b[@"alias"] = alias ?: @"";
        [self flushAsyncDebounced_unlocked];
        if (alias.length > 0) {
            NSArray *recs = b[@"records"];
            if ([recs isKindOfClass:[NSArray class]]) {
                for (NSDictionary *rec in recs) {
                    if (![rec isKindOfClass:[NSDictionary class]] || [rec[@"reversed"] boolValue] || [rec[@"fromCloud"] boolValue]) continue;
                    NSString *rid = rec[@"id"];
                    if (![rid isKindOfClass:[NSString class]] || rid.length == 0) continue;
                    latestRid = [rid copy];
                    latestDelta = [rec[@"delta"] integerValue];
                    latestMeters = [rec[@"meters"] integerValue];
                    latestKind = [rec[@"kind"] isKindOfClass:[NSString class]] ? rec[@"kind"] : WXMemberCreditKind;
                    latestNote = [rec[@"note"] isKindOfClass:[NSString class]] ? rec[@"note"] : @"";
                    latestStamp = [rec[@"stamp"] doubleValue] > 0 ? [rec[@"stamp"] doubleValue] : [[NSDate date] timeIntervalSince1970];
                    break;
                }
            }
        }
    }
    [_lock unlock];
    if (latestRid.length > 0 && resolvedWxid.length > 0) {
        dispatch_async(dispatch_get_main_queue(), ^{
            NSDictionary *profileEvent = [self syncEventDictionaryWithRecordID:latestRid wxid:resolvedWxid
                delta:latestDelta meters:latestMeters kind:latestKind note:latestNote stamp:latestStamp];
            [[WXSyncService sharedService] pushEvents:@[profileEvent] completion:nil];
        });
    }
}

- (NSString *)aliasForWxid:(NSString *)wxid {
    if (wxid.length == 0) return wxid;
    [_lock lock];
    wxid = [self resolvedWxidForWxid:wxid];
    NSDictionary *b = _db[wxid];
    NSString *a = b[@"alias"];
    [_lock unlock];
    if (a.length > 0) return a;
    // 占位客户（旧版识别失败产生）明确标出来，方便在后台合并/删除清理
    if ([wxid hasPrefix:@"__"]) return [@"未识别客户(占位) " stringByAppendingString:wxid];
    // 没手动备注 -> 读微信通讯录的备注名/昵称，比 wxid 后 8 位友好得多
    NSString *contactName = [WXContactHelper displayNameForWxid:wxid];
    if (contactName.length > 0) return contactName;
    if (wxid.length <= 8) return wxid;
    return [wxid substringFromIndex:wxid.length - 8];
}

- (void)setTags:(NSArray<NSString *> *)tags forWxid:(NSString *)wxid {
    if (wxid.length == 0) return;
    [_lock lock];
    wxid = [self resolvedWxidForWxid:wxid];
    NSMutableDictionary *b = [self bucketForWxid:wxid create:YES];
    if (b) {
        b[@"tags"] = tags ?: @[];
        [self flushAsyncDebounced_unlocked];
    }
    [_lock unlock];
}

- (NSArray<NSString *> *)tagsForWxid:(NSString *)wxid {
    if (wxid.length == 0) return @[];
    [_lock lock];
    wxid = [self resolvedWxidForWxid:wxid];
    NSArray *tags = _db[wxid][@"tags"];
    [_lock unlock];
    return [tags isKindOfClass:[NSArray class]] ? tags : @[];
}

#pragma mark - 客户指令权限（v0.9）

- (BOOL)queryAllowedForWxid:(NSString *)wxid {
    if (wxid.length == 0) return NO;
    // 客户可能还用合并前的旧 wxid 发查询，映射后再判断授权
    NSString *real = [self resolvedWxidForWxid:wxid] ?: wxid;
    [_lock lock];
    BOOL allowed = [_db[real][@"queryAllowed"] boolValue];
    [_lock unlock];
    return allowed;
}

/// 商城认领码（6 位，10 分钟有效）：本机签发。未过期的码直接复用，不重新生成；
/// 过期或已被标记已用的才生成新码并同步落盘。落盘失败恢复旧值并返回 nil。
/// 注意：一次一用由后端校验，本机只负责生成与复用，不在这里标记已用。
- (NSString *)claimCodeForWxid:(NSString *)wxid {
    if (wxid.length == 0) return nil;
    [_lock lock];
    wxid = [self resolvedWxidForWxid:wxid];
    NSMutableDictionary *b = [self bucketForWxid:wxid create:YES];
    if (!b) { [_lock unlock]; return nil; }
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    NSString *code = b[@"claimCode"];
    NSTimeInterval expiresAt = [b[@"claimCodeExpiresAt"] doubleValue];
    BOOL usable = [code isKindOfClass:[NSString class]] && code.length == 6 &&
                  now < expiresAt && ![b[@"claimCodeUsed"] boolValue];
    if (!usable) {
        NSString *oldCode = [code isKindOfClass:[NSString class]] ? code : nil;
        NSTimeInterval oldExpires = expiresAt;
        code = [NSString stringWithFormat:@"%u", 100000 + arc4random_uniform(900000)];
        b[@"claimCode"] = code;
        b[@"claimCodeExpiresAt"] = @(now + 600);
        [b removeObjectForKey:@"claimCodeUsed"];
        if (![self writeDatabase_unlockedWithNotification:YES]) {
            // 落盘失败：恢复旧码，不展示一个没存下来的新码
            if (oldCode) { b[@"claimCode"] = oldCode; b[@"claimCodeExpiresAt"] = @(oldExpires); }
            else { [b removeObjectForKey:@"claimCode"]; [b removeObjectForKey:@"claimCodeExpiresAt"]; }
            [_lock unlock];
            return nil;
        }
    }
    [_lock unlock];
    return code;
}

- (NSDate *)claimCodeExpiresAtForWxid:(NSString *)wxid {
    if (wxid.length == 0) return nil;
    [_lock lock];
    wxid = [self resolvedWxidForWxid:wxid];
    NSTimeInterval ts = [_db[wxid][@"claimCodeExpiresAt"] doubleValue];
    [_lock unlock];
    return ts > 0 ? [NSDate dateWithTimeIntervalSince1970:ts] : nil;
}


#pragma mark - 同步资料（H3）与专链（#会员）

/// 组装一条同步事件：基础字段 + 该客户的同步资料（只带非空值）。
- (NSDictionary *)syncEventDictionaryWithRecordID:(NSString *)recordID wxid:(NSString *)wxid
    delta:(NSInteger)delta meters:(NSInteger)meters kind:(NSString *)kind
    note:(NSString *)note stamp:(NSTimeInterval)stamp {
    NSMutableDictionary *event = [NSMutableDictionary dictionaryWithDictionary:@{
        @"record_id": recordID ?: @"",
        @"wxid": wxid ?: @"",
        @"delta": @(delta),
        @"meters": @(meters),
        @"kind": kind ?: WXMemberCreditKind,
        @"note": note ?: @"",
        @"stamp": @(stamp)
    }];
    NSDictionary *profile = [self syncProfileForWxid:wxid];
    [event addEntriesFromDictionary:profile];
    return event;
}

/// 从一段收货地址里解析城市：先去掉省（全名/简称），再取第一个“市/自治州/盟/地区”。
/// 直辖市地址（“北京市朝阳区…”）去省后只剩区，没有市，返回 @""（省已够用）。
+ (NSDictionary<NSString *, NSArray<NSString *> *> *)chinaCityCatalog {
    static NSDictionary<NSString *, NSArray<NSString *> *> *catalog;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        catalog = @{
            @"石家庄":@[@"河北",@"石家庄市"],@"唐山":@[@"河北",@"唐山市"],@"秦皇岛":@[@"河北",@"秦皇岛市"],@"邯郸":@[@"河北",@"邯郸市"],@"邢台":@[@"河北",@"邢台市"],@"保定":@[@"河北",@"保定市"],@"张家口":@[@"河北",@"张家口市"],@"承德":@[@"河北",@"承德市"],@"沧州":@[@"河北",@"沧州市"],@"廊坊":@[@"河北",@"廊坊市"],@"衡水":@[@"河北",@"衡水市"],
            @"太原":@[@"山西",@"太原市"],@"大同":@[@"山西",@"大同市"],@"阳泉":@[@"山西",@"阳泉市"],@"长治":@[@"山西",@"长治市"],@"晋城":@[@"山西",@"晋城市"],@"朔州":@[@"山西",@"朔州市"],@"晋中":@[@"山西",@"晋中市"],@"运城":@[@"山西",@"运城市"],@"忻州":@[@"山西",@"忻州市"],@"临汾":@[@"山西",@"临汾市"],@"吕梁":@[@"山西",@"吕梁市"],
            @"呼和浩特":@[@"内蒙古",@"呼和浩特市"],@"包头":@[@"内蒙古",@"包头市"],@"乌海":@[@"内蒙古",@"乌海市"],@"赤峰":@[@"内蒙古",@"赤峰市"],@"通辽":@[@"内蒙古",@"通辽市"],@"鄂尔多斯":@[@"内蒙古",@"鄂尔多斯市"],@"呼伦贝尔":@[@"内蒙古",@"呼伦贝尔市"],@"巴彦淖尔":@[@"内蒙古",@"巴彦淖尔市"],@"乌兰察布":@[@"内蒙古",@"乌兰察布市"],
            @"沈阳":@[@"辽宁",@"沈阳市"],@"大连":@[@"辽宁",@"大连市"],@"鞍山":@[@"辽宁",@"鞍山市"],@"抚顺":@[@"辽宁",@"抚顺市"],@"本溪":@[@"辽宁",@"本溪市"],@"丹东":@[@"辽宁",@"丹东市"],@"锦州":@[@"辽宁",@"锦州市"],@"营口":@[@"辽宁",@"营口市"],@"阜新":@[@"辽宁",@"阜新市"],@"辽阳":@[@"辽宁",@"辽阳市"],@"盘锦":@[@"辽宁",@"盘锦市"],@"铁岭":@[@"辽宁",@"铁岭市"],@"朝阳":@[@"辽宁",@"朝阳市"],@"葫芦岛":@[@"辽宁",@"葫芦岛市"],
            @"长春":@[@"吉林",@"长春市"],@"吉林市":@[@"吉林",@"吉林市"],@"吉林省":@[@"吉林",@"吉林市"],@"四平":@[@"吉林",@"四平市"],@"辽源":@[@"吉林",@"辽源市"],@"通化":@[@"吉林",@"通化市"],@"白山":@[@"吉林",@"白山市"],@"松原":@[@"吉林",@"松原市"],@"白城":@[@"吉林",@"白城市"],@"延边":@[@"吉林",@"延边州"],
            @"哈尔滨":@[@"黑龙江",@"哈尔滨市"],@"齐齐哈尔":@[@"黑龙江",@"齐齐哈尔市"],@"鸡西":@[@"黑龙江",@"鸡西市"],@"鹤岗":@[@"黑龙江",@"鹤岗市"],@"双鸭山":@[@"黑龙江",@"双鸭山市"],@"大庆":@[@"黑龙江",@"大庆市"],@"伊春":@[@"黑龙江",@"伊春市"],@"佳木斯":@[@"黑龙江",@"佳木斯市"],@"七台河":@[@"黑龙江",@"七台河市"],@"牡丹江":@[@"黑龙江",@"牡丹江市"],@"黑河":@[@"黑龙江",@"黑河市"],@"绥化":@[@"黑龙江",@"绥化市"],@"大兴安岭":@[@"黑龙江",@"大兴安岭地区"],
            @"南京":@[@"江苏",@"南京市"],@"无锡":@[@"江苏",@"无锡市"],@"徐州":@[@"江苏",@"徐州市"],@"常州":@[@"江苏",@"常州市"],@"苏州":@[@"江苏",@"苏州市"],@"南通":@[@"江苏",@"南通市"],@"连云港":@[@"江苏",@"连云港市"],@"淮安":@[@"江苏",@"淮安市"],@"盐城":@[@"江苏",@"盐城市"],@"扬州":@[@"江苏",@"扬州市"],@"镇江":@[@"江苏",@"镇江市"],@"泰州":@[@"江苏",@"泰州市"],@"宿迁":@[@"江苏",@"宿迁市"],@"常熟":@[@"江苏",@"苏州市"],@"昆山":@[@"江苏",@"苏州市"],@"张家港":@[@"江苏",@"苏州市"],@"太仓":@[@"江苏",@"苏州市"],@"吴江":@[@"江苏",@"苏州市"],@"江阴":@[@"江苏",@"无锡市"],@"宜兴":@[@"江苏",@"无锡市"],@"海门":@[@"江苏",@"南通市"],@"如皋":@[@"江苏",@"南通市"],@"启东":@[@"江苏",@"南通市"],@"丹阳":@[@"江苏",@"镇江市"],
            @"杭州":@[@"浙江",@"杭州市"],@"宁波":@[@"浙江",@"宁波市"],@"温州":@[@"浙江",@"温州市"],@"嘉兴":@[@"浙江",@"嘉兴市"],@"湖州":@[@"浙江",@"湖州市"],@"绍兴":@[@"浙江",@"绍兴市"],@"金华":@[@"浙江",@"金华市"],@"衢州":@[@"浙江",@"衢州市"],@"舟山":@[@"浙江",@"舟山市"],@"台州":@[@"浙江",@"台州市"],@"丽水":@[@"浙江",@"丽水市"],@"柯桥":@[@"浙江",@"绍兴市"],@"诸暨":@[@"浙江",@"绍兴市"],@"上虞":@[@"浙江",@"绍兴市"],@"嵊州":@[@"浙江",@"绍兴市"],@"新昌":@[@"浙江",@"绍兴市"],@"义乌":@[@"浙江",@"金华市"],@"东阳":@[@"浙江",@"金华市"],@"永康":@[@"浙江",@"金华市"],@"兰溪":@[@"浙江",@"金华市"],@"海宁":@[@"浙江",@"嘉兴市"],@"桐乡":@[@"浙江",@"嘉兴市"],@"平湖":@[@"浙江",@"嘉兴市"],@"嘉善":@[@"浙江",@"嘉兴市"],@"慈溪":@[@"浙江",@"宁波市"],@"余姚":@[@"浙江",@"宁波市"],@"瑞安":@[@"浙江",@"温州市"],@"乐清":@[@"浙江",@"温州市"],@"苍南":@[@"浙江",@"温州市"],@"温岭":@[@"浙江",@"台州市"],@"临海":@[@"浙江",@"台州市"],@"玉环":@[@"浙江",@"台州市"],@"萧山":@[@"浙江",@"杭州市"],@"余杭":@[@"浙江",@"杭州市"],@"织里":@[@"浙江",@"湖州市"],
            @"合肥":@[@"安徽",@"合肥市"],@"芜湖":@[@"安徽",@"芜湖市"],@"蚌埠":@[@"安徽",@"蚌埠市"],@"淮南":@[@"安徽",@"淮南市"],@"马鞍山":@[@"安徽",@"马鞍山市"],@"淮北":@[@"安徽",@"淮北市"],@"铜陵":@[@"安徽",@"铜陵市"],@"安庆":@[@"安徽",@"安庆市"],@"黄山":@[@"安徽",@"黄山市"],@"滁州":@[@"安徽",@"滁州市"],@"阜阳":@[@"安徽",@"阜阳市"],@"宿州":@[@"安徽",@"宿州市"],@"六安":@[@"安徽",@"六安市"],@"亳州":@[@"安徽",@"亳州市"],@"池州":@[@"安徽",@"池州市"],@"宣城":@[@"安徽",@"宣城市"],
            @"福州":@[@"福建",@"福州市"],@"厦门":@[@"福建",@"厦门市"],@"莆田":@[@"福建",@"莆田市"],@"三明":@[@"福建",@"三明市"],@"泉州":@[@"福建",@"泉州市"],@"漳州":@[@"福建",@"漳州市"],@"南平":@[@"福建",@"南平市"],@"龙岩":@[@"福建",@"龙岩市"],@"宁德":@[@"福建",@"宁德市"],@"石狮":@[@"福建",@"泉州市"],@"晋江":@[@"福建",@"泉州市"],@"南安":@[@"福建",@"泉州市"],@"福清":@[@"福建",@"福州市"],
            @"南昌":@[@"江西",@"南昌市"],@"景德镇":@[@"江西",@"景德镇市"],@"萍乡":@[@"江西",@"萍乡市"],@"九江":@[@"江西",@"九江市"],@"新余":@[@"江西",@"新余市"],@"鹰潭":@[@"江西",@"鹰潭市"],@"赣州":@[@"江西",@"赣州市"],@"吉安":@[@"江西",@"吉安市"],@"宜春":@[@"江西",@"宜春市"],@"抚州":@[@"江西",@"抚州市"],@"上饶":@[@"江西",@"上饶市"],
            @"济南":@[@"山东",@"济南市"],@"青岛":@[@"山东",@"青岛市"],@"淄博":@[@"山东",@"淄博市"],@"枣庄":@[@"山东",@"枣庄市"],@"东营":@[@"山东",@"东营市"],@"烟台":@[@"山东",@"烟台市"],@"潍坊":@[@"山东",@"潍坊市"],@"济宁":@[@"山东",@"济宁市"],@"泰安":@[@"山东",@"泰安市"],@"威海":@[@"山东",@"威海市"],@"日照":@[@"山东",@"日照市"],@"临沂":@[@"山东",@"临沂市"],@"德州":@[@"山东",@"德州市"],@"聊城":@[@"山东",@"聊城市"],@"滨州":@[@"山东",@"滨州市"],@"菏泽":@[@"山东",@"菏泽市"],@"即墨":@[@"山东",@"青岛市"],@"胶州":@[@"山东",@"青岛市"],@"寿光":@[@"山东",@"潍坊市"],
            @"郑州":@[@"河南",@"郑州市"],@"开封":@[@"河南",@"开封市"],@"洛阳":@[@"河南",@"洛阳市"],@"平顶山":@[@"河南",@"平顶山市"],@"安阳":@[@"河南",@"安阳市"],@"鹤壁":@[@"河南",@"鹤壁市"],@"新乡":@[@"河南",@"新乡市"],@"焦作":@[@"河南",@"焦作市"],@"濮阳":@[@"河南",@"濮阳市"],@"许昌":@[@"河南",@"许昌市"],@"漯河":@[@"河南",@"漯河市"],@"三门峡":@[@"河南",@"三门峡市"],@"南阳":@[@"河南",@"南阳市"],@"商丘":@[@"河南",@"商丘市"],@"信阳":@[@"河南",@"信阳市"],@"周口":@[@"河南",@"周口市"],@"驻马店":@[@"河南",@"驻马店市"],@"济源":@[@"河南",@"济源市"],@"新郑":@[@"河南",@"郑州市"],
            @"武汉":@[@"湖北",@"武汉市"],@"黄石":@[@"湖北",@"黄石市"],@"十堰":@[@"湖北",@"十堰市"],@"宜昌":@[@"湖北",@"宜昌市"],@"襄阳":@[@"湖北",@"襄阳市"],@"鄂州":@[@"湖北",@"鄂州市"],@"荆门":@[@"湖北",@"荆门市"],@"孝感":@[@"湖北",@"孝感市"],@"荆州":@[@"湖北",@"荆州市"],@"黄冈":@[@"湖北",@"黄冈市"],@"咸宁":@[@"湖北",@"咸宁市"],@"随州":@[@"湖北",@"随州市"],@"恩施":@[@"湖北",@"恩施州"],@"仙桃":@[@"湖北",@"仙桃市"],@"天门":@[@"湖北",@"天门市"],@"潜江":@[@"湖北",@"潜江市"],
            @"长沙":@[@"湖南",@"长沙市"],@"株洲":@[@"湖南",@"株洲市"],@"湘潭":@[@"湖南",@"湘潭市"],@"衡阳":@[@"湖南",@"衡阳市"],@"邵阳":@[@"湖南",@"邵阳市"],@"岳阳":@[@"湖南",@"岳阳市"],@"常德":@[@"湖南",@"常德市"],@"张家界":@[@"湖南",@"张家界市"],@"益阳":@[@"湖南",@"益阳市"],@"郴州":@[@"湖南",@"郴州市"],@"永州":@[@"湖南",@"永州市"],@"怀化":@[@"湖南",@"怀化市"],@"娄底":@[@"湖南",@"娄底市"],@"湘西":@[@"湖南",@"湘西州"],@"浏阳":@[@"湖南",@"长沙市"],@"株洲芦淞":@[@"湖南",@"株洲市"],
            @"广州":@[@"广东",@"广州市"],@"韶关":@[@"广东",@"韶关市"],@"深圳":@[@"广东",@"深圳市"],@"珠海":@[@"广东",@"珠海市"],@"汕头":@[@"广东",@"汕头市"],@"佛山":@[@"广东",@"佛山市"],@"江门":@[@"广东",@"江门市"],@"湛江":@[@"广东",@"湛江市"],@"茂名":@[@"广东",@"茂名市"],@"肇庆":@[@"广东",@"肇庆市"],@"惠州":@[@"广东",@"惠州市"],@"梅州":@[@"广东",@"梅州市"],@"汕尾":@[@"广东",@"汕尾市"],@"河源":@[@"广东",@"河源市"],@"阳江":@[@"广东",@"阳江市"],@"清远":@[@"广东",@"清远市"],@"东莞":@[@"广东",@"东莞市"],@"中山":@[@"广东",@"中山市"],@"潮州":@[@"广东",@"潮州市"],@"揭阳":@[@"广东",@"揭阳市"],@"云浮":@[@"广东",@"云浮市"],@"虎门":@[@"广东",@"东莞市"],@"大朗":@[@"广东",@"东莞市"],@"狮山":@[@"广东",@"佛山市"],@"顺德":@[@"广东",@"佛山市"],@"南海":@[@"广东",@"佛山市"],@"番禺":@[@"广东",@"广州市"],@"增城":@[@"广东",@"广州市"],@"中大":@[@"广东",@"广州市"],@"普宁":@[@"广东",@"揭阳市"],@"沙溪":@[@"广东",@"中山市"],
            @"南宁":@[@"广西",@"南宁市"],@"柳州":@[@"广西",@"柳州市"],@"桂林":@[@"广西",@"桂林市"],@"梧州":@[@"广西",@"梧州市"],@"北海":@[@"广西",@"北海市"],@"防城港":@[@"广西",@"防城港市"],@"钦州":@[@"广西",@"钦州市"],@"贵港":@[@"广西",@"贵港市"],@"玉林":@[@"广西",@"玉林市"],@"百色":@[@"广西",@"百色市"],@"贺州":@[@"广西",@"贺州市"],@"河池":@[@"广西",@"河池市"],@"来宾":@[@"广西",@"来宾市"],@"崇左":@[@"广西",@"崇左市"],
            @"海口":@[@"海南",@"海口市"],@"三亚":@[@"海南",@"三亚市"],@"三沙":@[@"海南",@"三沙市"],@"儋州":@[@"海南",@"儋州市"],
            @"成都":@[@"四川",@"成都市"],@"自贡":@[@"四川",@"自贡市"],@"攀枝花":@[@"四川",@"攀枝花市"],@"泸州":@[@"四川",@"泸州市"],@"德阳":@[@"四川",@"德阳市"],@"绵阳":@[@"四川",@"绵阳市"],@"广元":@[@"四川",@"广元市"],@"遂宁":@[@"四川",@"遂宁市"],@"内江":@[@"四川",@"内江市"],@"乐山":@[@"四川",@"乐山市"],@"南充":@[@"四川",@"南充市"],@"眉山":@[@"四川",@"眉山市"],@"宜宾":@[@"四川",@"宜宾市"],@"广安":@[@"四川",@"广安市"],@"达州":@[@"四川",@"达州市"],@"雅安":@[@"四川",@"雅安市"],@"巴中":@[@"四川",@"巴中市"],@"资阳":@[@"四川",@"资阳市"],@"凉山":@[@"四川",@"凉山州"],
            @"贵阳":@[@"贵州",@"贵阳市"],@"六盘水":@[@"贵州",@"六盘水市"],@"遵义":@[@"贵州",@"遵义市"],@"安顺":@[@"贵州",@"安顺市"],@"毕节":@[@"贵州",@"毕节市"],@"铜仁":@[@"贵州",@"铜仁市"],@"黔西南":@[@"贵州",@"黔西南州"],@"黔东南":@[@"贵州",@"黔东南州"],@"黔南":@[@"贵州",@"黔南州"],
            @"昆明":@[@"云南",@"昆明市"],@"曲靖":@[@"云南",@"曲靖市"],@"玉溪":@[@"云南",@"玉溪市"],@"保山":@[@"云南",@"保山市"],@"昭通":@[@"云南",@"昭通市"],@"丽江":@[@"云南",@"丽江市"],@"普洱":@[@"云南",@"普洱市"],@"临沧":@[@"云南",@"临沧市"],@"大理":@[@"云南",@"大理州"],@"红河":@[@"云南",@"红河州"],@"西双版纳":@[@"云南",@"西双版纳州"],
            @"拉萨":@[@"西藏",@"拉萨市"],@"日喀则":@[@"西藏",@"日喀则市"],@"昌都":@[@"西藏",@"昌都市"],@"林芝":@[@"西藏",@"林芝市"],
            @"西安":@[@"陕西",@"西安市"],@"铜川":@[@"陕西",@"铜川市"],@"宝鸡":@[@"陕西",@"宝鸡市"],@"咸阳":@[@"陕西",@"咸阳市"],@"渭南":@[@"陕西",@"渭南市"],@"延安":@[@"陕西",@"延安市"],@"汉中":@[@"陕西",@"汉中市"],@"榆林":@[@"陕西",@"榆林市"],@"安康":@[@"陕西",@"安康市"],@"商洛":@[@"陕西",@"商洛市"],
            @"兰州":@[@"甘肃",@"兰州市"],@"嘉峪关":@[@"甘肃",@"嘉峪关市"],@"金昌":@[@"甘肃",@"金昌市"],@"白银":@[@"甘肃",@"白银市"],@"天水":@[@"甘肃",@"天水市"],@"武威":@[@"甘肃",@"武威市"],@"张掖":@[@"甘肃",@"张掖市"],@"平凉":@[@"甘肃",@"平凉市"],@"酒泉":@[@"甘肃",@"酒泉市"],@"庆阳":@[@"甘肃",@"庆阳市"],@"定西":@[@"甘肃",@"定西市"],@"陇南":@[@"甘肃",@"陇南市"],
            @"西宁":@[@"青海",@"西宁市"],@"海东":@[@"青海",@"海东市"],
            @"银川":@[@"宁夏",@"银川市"],@"石嘴山":@[@"宁夏",@"石嘴山市"],@"吴忠":@[@"宁夏",@"吴忠市"],@"固原":@[@"宁夏",@"固原市"],@"中卫":@[@"宁夏",@"中卫市"],
            @"乌鲁木齐":@[@"新疆",@"乌鲁木齐市"],@"克拉玛依":@[@"新疆",@"克拉玛依市"],@"吐鲁番":@[@"新疆",@"吐鲁番市"],@"哈密":@[@"新疆",@"哈密市"],@"昌吉":@[@"新疆",@"昌吉州"],@"伊犁":@[@"新疆",@"伊犁州"],@"喀什":@[@"新疆",@"喀什地区"],@"阿克苏":@[@"新疆",@"阿克苏地区"],@"库尔勒":@[@"新疆",@"巴音郭楞州"]
        };
    });
    return catalog;
}

+ (NSArray<NSString *> *)sortedCityCatalogKeys {
    static NSArray<NSString *> *keys;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSDictionary<NSString *, NSArray<NSString *> *> *catalog = [self chinaCityCatalog];
        keys = [catalog.allKeys sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
            if (a.length != b.length) return a.length > b.length ? NSOrderedAscending : NSOrderedDescending;
            return [a compare:b];
        }];
    });
    return keys;
}

+ (NSArray<NSString *> *)matchedCityPairFromText:(NSString *)text preferredProvince:(NSString *)prefProv {
    if (text.length == 0) return nil;
    NSDictionary<NSString *, NSArray<NSString *> *> *catalog = [self chinaCityCatalog];
    // 先按 key 长度降序匹配前缀（如“石家庄”“景德镇”优先于短词）
    NSArray<NSString *> *keys = [self sortedCityCatalogKeys];
    for (NSString *k in keys) {
        NSArray<NSString *> *pair = catalog[k];
        if (prefProv.length > 0 && ![pair[0] isEqualToString:prefProv]) continue;
        if ([text hasPrefix:k]) return pair;
    }
    if (prefProv.length == 0) {
        for (NSString *k in keys) {
            if ([text containsString:k]) return catalog[k];
        }
    }
    return nil;
}

+ (NSString *)cityFromAddress:(NSString *)address {
    NSString *clean = [address stringByTrimmingCharactersInSet:
        [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (clean.length == 0) return @"";
    if ([clean hasPrefix:@"中国"]) {
        clean = [[clean substringFromIndex:2] stringByTrimmingCharactersInSet:
            [NSCharacterSet characterSetWithCharactersInString:@" \t\n，,、"]];
    }
    // 处理“吉林市…”开头，避免误剥成省名导致市名丢失
    if ([clean hasPrefix:@"吉林市"]) return @"吉林市";
    NSArray<NSString *> *regions = @[@"北京市", @"天津市", @"上海市", @"重庆市", @"河北省", @"山西省", @"辽宁省",
        @"吉林省", @"黑龙江省", @"江苏省", @"浙江省", @"安徽省", @"福建省", @"江西省", @"山东省", @"河南省",
        @"湖北省", @"湖南省", @"广东省", @"海南省", @"四川省", @"贵州省", @"云南省", @"陕西省", @"甘肃省",
        @"青海省", @"台湾省", @"内蒙古自治区", @"广西壮族自治区", @"西藏自治区", @"宁夏回族自治区",
        @"新疆维吾尔自治区", @"香港特别行政区", @"澳门特别行政区"];
    NSArray<NSString *> *shortRegions = @[@"内蒙古", @"广西", @"西藏", @"宁夏", @"新疆", @"香港", @"澳门"];
    NSString *matchedProv = @"";
    for (NSUInteger index = 0; index < regions.count; index++) {
        NSString *region = regions[index];
        NSString *shortName = index < regions.count - shortRegions.count ? [region substringToIndex:region.length - 1]
            : shortRegions[index - (regions.count - shortRegions.count)];
        if ([clean hasPrefix:region]) { matchedProv = shortName; clean = [clean substringFromIndex:region.length]; break; }
        if ([clean hasPrefix:shortName]) { matchedProv = shortName; clean = [clean substringFromIndex:shortName.length]; break; }
    }
    // 直辖市直接返回对应市名
    if ([matchedProv isEqualToString:@"北京"] || [matchedProv isEqualToString:@"天津"] ||
        [matchedProv isEqualToString:@"上海"] || [matchedProv isEqualToString:@"重庆"]) {
        return [matchedProv stringByAppendingString:@"市"];
    }
    // 去掉残留的“省/自治区/特别行政区”尾巴（简称剥离后可能剩下，如“浙江”+“省…”）
    for (NSString *tail in @[@"特别行政区", @"自治区", @"省"]) {
        if ([clean hasPrefix:tail]) { clean = [clean substringFromIndex:tail.length]; break; }
    }
    clean = [clean stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" \t\n，,、:：-"]];
    static NSRegularExpression *cityRegex = nil;
    static dispatch_once_t cityOnce;
    dispatch_once(&cityOnce, ^{
        cityRegex = [NSRegularExpression regularExpressionWithPattern:
            @"^(.{1,12}?(?:市|自治州|盟|地区))" options:0 error:nil];
    });
    NSTextCheckingResult *match = [cityRegex firstMatchInString:clean options:0
        range:NSMakeRange(0, clean.length)];
    if (match) return [clean substringWithRange:[match rangeAtIndex:1]];
    // 兜底：无“市”字简称（如“安徽阜阳”、“江西 南昌”、“柯桥”等），用内置全国省市词库判断
    NSArray<NSString *> *pair = [self matchedCityPairFromText:clean preferredProvince:matchedProv];
    if (pair.count >= 2) return pair[1];
    return @"";
}

- (NSString *)provinceForWxid:(NSString *)wxid {
    if (wxid.length == 0) return @"";
    [_lock lock];
    wxid = [self resolvedWxidForWxid:wxid];
    NSDictionary *shipping = _db[wxid][@"shipping"];
    NSString *province = @"";
    if ([shipping isKindOfClass:[NSDictionary class]]) {
        province = [WXPointsStore shippingProvinceFromAddress:shipping[@"province"] ?: @""];
        if (province.length == 0) {
            province = [WXPointsStore shippingProvinceFromAddress:shipping[@"address"] ?: @""];
        }
        if (province.length == 0) {
            NSArray<NSString *> *pair = [WXPointsStore matchedCityPairFromText:(shipping[@"address"] ?: @"") preferredProvince:@""];
            if (pair.count >= 1) province = pair[0];
        }
    }
    [_lock unlock];
    return province;
}

- (NSString *)cityForWxid:(NSString *)wxid {
    if (wxid.length == 0) return @"";
    [_lock lock];
    wxid = [self resolvedWxidForWxid:wxid];
    NSDictionary *shipping = _db[wxid][@"shipping"];
    NSString *city = [shipping isKindOfClass:[NSDictionary class]] ? shipping[@"city"] : nil;
    NSString *address = [shipping isKindOfClass:[NSDictionary class]] ? shipping[@"address"] : nil;
    [_lock unlock];
    if ([city isKindOfClass:[NSString class]] && city.length > 0) return city;
    return [[self class] cityFromAddress:address ?: @""];
}

- (NSDictionary<NSString *, NSString *> *)syncProfileForWxid:(NSString *)wxid {
    if (wxid.length == 0) return @{};
    [_lock lock];
    wxid = [self resolvedWxidForWxid:wxid];
    NSDictionary *bucket = _db[wxid];
    NSString *alias = bucket[@"alias"];
    if (![alias isKindOfClass:[NSString class]]) alias = @"";
    [_lock unlock];
    if (alias.length == 0 && ![wxid hasPrefix:@"__"]) {
        __block NSString *resolved = @"";
        if ([NSThread isMainThread]) {
            resolved = [WXContactHelper resolvedDisplayNameForWxid:wxid] ?: @"";
        } else {
            dispatch_sync(dispatch_get_main_queue(), ^{
                resolved = [WXContactHelper resolvedDisplayNameForWxid:wxid] ?: @"";
            });
        }
        if (resolved.length > 0 && ![resolved isEqualToString:wxid]) {
            alias = resolved;
        }
    }
    NSMutableDictionary *profile = [NSMutableDictionary dictionary];
    if (alias.length > 0) profile[@"alias"] = alias;
    NSString *province = [self provinceForWxid:wxid];
    if (province.length > 0) profile[@"province"] = province;
    NSString *city = [self cityForWxid:wxid];
    if (city.length > 0) profile[@"city"] = city;
    return profile;
}

/// 强制重新生成认领码（补发入口用）：不复用未过期的旧码。落盘失败恢复旧值并返回 nil。
- (NSString *)regenerateClaimCodeForWxid:(NSString *)wxid {
    if (wxid.length == 0) return nil;
    [_lock lock];
    wxid = [self resolvedWxidForWxid:wxid];
    NSMutableDictionary *b = [self bucketForWxid:wxid create:YES];
    if (!b) { [_lock unlock]; return nil; }
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    NSString *oldCode = [b[@"claimCode"] isKindOfClass:[NSString class]] ? b[@"claimCode"] : nil;
    NSTimeInterval oldExpires = [b[@"claimCodeExpiresAt"] doubleValue];
    NSString *code = [NSString stringWithFormat:@"%u", 100000 + arc4random_uniform(900000)];
    b[@"claimCode"] = code;
    b[@"claimCodeExpiresAt"] = @(now + 600);
    [b removeObjectForKey:@"claimCodeUsed"];
    if (![self writeDatabase_unlockedWithNotification:YES]) {
        if (oldCode) { b[@"claimCode"] = oldCode; b[@"claimCodeExpiresAt"] = @(oldExpires); }
        else { [b removeObjectForKey:@"claimCode"]; [b removeObjectForKey:@"claimCodeExpiresAt"]; }
        [_lock unlock];
        return nil;
    }
    [_lock unlock];
    return code;
}

#pragma mark - 专链 token（#会员，随客户记录存本地 plist）

- (NSString *)memberLinkTokenForWxid:(NSString *)wxid {
    if (wxid.length == 0) return nil;
    [_lock lock];
    wxid = [self resolvedWxidForWxid:wxid];
    NSString *token = _db[wxid][@"memberLinkToken"];
    [_lock unlock];
    return [token isKindOfClass:[NSString class]] && token.length > 0 ? token : nil;
}

- (BOOL)setMemberLinkToken:(NSString *)token forWxid:(NSString *)wxid createdAt:(NSDate *)createdAt {
    if (![token isKindOfClass:[NSString class]] || token.length == 0 || wxid.length == 0) return NO;
    [_lock lock];
    wxid = [self resolvedWxidForWxid:wxid];
    NSMutableDictionary *b = [self bucketForWxid:wxid create:YES];
    if (!b) { [_lock unlock]; return NO; }
    NSString *existingAlias = [b[@"alias"] isKindOfClass:[NSString class]] ? b[@"alias"] : @"";
    if (existingAlias.length == 0 && ![wxid hasPrefix:@"__"] && [NSThread isMainThread]) {
        NSString *resolved = [WXContactHelper resolvedDisplayNameForWxid:wxid];
        if (resolved.length > 0 && ![resolved isEqualToString:wxid]) {
            b[@"alias"] = resolved;
        }
    }
    id prevToken = b[@"memberLinkToken"];
    id prevCreated = b[@"memberLinkCreatedAt"];
    BOOL wasDirty = self.dirty;
    b[@"memberLinkToken"] = token;
    b[@"memberLinkCreatedAt"] = @([(createdAt ?: [NSDate date]) timeIntervalSince1970]);
    BOOL saved = [self writeDatabase_unlockedWithNotification:YES];
    if (!saved) {
        if (prevToken) b[@"memberLinkToken"] = prevToken; else [b removeObjectForKey:@"memberLinkToken"];
        if (prevCreated) b[@"memberLinkCreatedAt"] = prevCreated; else [b removeObjectForKey:@"memberLinkCreatedAt"];
        self.dirty = wasDirty;
    }
    [_lock unlock];
    return saved;
}

- (NSString *)generateMemberLinkTokenForWxid:(NSString *)wxid {
    if (wxid.length == 0) return nil;
    uint8_t bytes[16];
    if (SecRandomCopyBytes(kSecRandomDefault, sizeof(bytes), bytes) != errSecSuccess) return nil;
    NSMutableString *token = [NSMutableString stringWithCapacity:32];
    for (int i = 0; i < 16; i++) [token appendFormat:@"%02x", bytes[i]];
    if (![self setMemberLinkToken:token forWxid:wxid createdAt:[NSDate date]]) return nil;
    return token;
}

- (NSDate *)memberLinkCreatedAtForWxid:(NSString *)wxid {
    if (wxid.length == 0) return nil;
    [_lock lock];
    wxid = [self resolvedWxidForWxid:wxid];
    NSTimeInterval ts = [_db[wxid][@"memberLinkCreatedAt"] doubleValue];
    [_lock unlock];
    return ts > 0 ? [NSDate dateWithTimeIntervalSince1970:ts] : nil;
}

- (NSString *)memberLinkForWxid:(NSString *)wxid {
    NSString *token = [self memberLinkTokenForWxid:wxid];
    if (token.length == 0) return nil;
    NSString *mall = [WXSyncService currentMallURL] ?: @"";
    while (mall.length > 0 && [mall hasSuffix:@"/"]) mall = [mall substringToIndex:mall.length - 1];
    return [NSString stringWithFormat:@"%@/?t=%@", mall, token];
}

+ (BOOL)isValidMemberShortLink:(NSString *)link {
    if (![link isKindOfClass:[NSString class]]) return NO;
    NSString *trimmed = [link stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmed.length == 0) return NO;
    NSURLComponents *comp = [NSURLComponents componentsWithString:trimmed];
    if (!comp) return NO;
    if (![[comp.scheme lowercaseString] isEqualToString:@"https"]) return NO;
    if (comp.user.length || comp.password.length || comp.port != nil || comp.query != nil || comp.fragment != nil) return NO;
    NSString *host = [comp.host lowercaseString];
    if (!host.length) return NO;
    NSString *mallStr = [WXSyncService currentMallURL] ?: kWXMemberMallURL;
    NSString *expectedHost = [[[NSURLComponents componentsWithString:mallStr].host lowercaseString] length]
        ? [[NSURLComponents componentsWithString:mallStr].host lowercaseString]
        : @"zyibo.cn";
    if (![host isEqualToString:expectedHost]) return NO;
    NSString *path = comp.path ?: @"";
    return [path rangeOfString:@"^/[A-Za-z0-9]{3}\\z" options:NSRegularExpressionSearch].location == 0;
}

- (NSString *)memberShortLinkForWxid:(NSString *)wxid {
    if (wxid.length == 0) return nil;
    [_lock lock];
    wxid = [self resolvedWxidForWxid:wxid];
    NSString *link = _db[wxid][@"memberShortLink"];
    [_lock unlock];
    if (![[self class] isValidMemberShortLink:link]) return nil;
    return [link stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

- (BOOL)setMemberShortLink:(NSString *)link forWxid:(NSString *)wxid {
    if (wxid.length == 0) return NO;
    NSString *clean = [[self class] isValidMemberShortLink:link]
        ? [link stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]
        : nil;
    [_lock lock];
    wxid = [self resolvedWxidForWxid:wxid];
    BOOL existedBefore = (_db[wxid] != nil);
    NSMutableDictionary *b = [self bucketForWxid:wxid create:(clean != nil)];
    if (!b) { [_lock unlock]; return (clean == nil); }
    NSString *prev = [b[@"memberShortLink"] isKindOfClass:[NSString class]] ? b[@"memberShortLink"] : nil;
    if ((prev == nil && clean == nil) || (prev && clean && [prev isEqualToString:clean])) {
        [_lock unlock];
        return YES;
    }
    BOOL wasDirty = self.dirty;
    if (clean) b[@"memberShortLink"] = clean;
    else [b removeObjectForKey:@"memberShortLink"];
    BOOL saved = [self writeDatabase_unlockedWithNotification:NO];
    if (!saved) {
        NSLog(@"[WeChatPoints] setMemberShortLink write failed for %@", wxid);
        if (!existedBefore) {
            [_db removeObjectForKey:wxid];
        } else {
            if (prev) b[@"memberShortLink"] = prev; else [b removeObjectForKey:@"memberShortLink"];
        }
        self.dirty = wasDirty;
    }
    [_lock unlock];
    return saved;
}

- (BOOL)syncMemberShortLinks:(NSDictionary<NSString *, NSString *> *)links {
    return [self syncMemberShortLinks:links complete:YES revokedWxids:nil];
}

- (BOOL)syncMemberShortLinks:(NSDictionary<NSString *, NSString *> *)links
                    complete:(BOOL)complete
                revokedWxids:(NSArray<NSString *> *)revokedWxids {
    if (![links isKindOfClass:[NSDictionary class]]) return NO;
    [_lock lock];
    NSMutableDictionary<NSString *, NSString *> *normalized = [NSMutableDictionary dictionary];
    for (id rawKey in links) {
        if (![rawKey isKindOfClass:[NSString class]] || ![rawKey length]) continue;
        id rawVal = links[rawKey];
        if (![[self class] isValidMemberShortLink:rawVal]) continue;
        NSString *resolved = [self resolvedWxidForWxid:rawKey] ?: rawKey;
        if (normalized[resolved] && ![rawKey isEqualToString:resolved]) continue;
        normalized[resolved] = [(NSString *)rawVal stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    }
    NSMutableSet<NSString *> *revokedSet = [NSMutableSet set];
    if ([revokedWxids isKindOfClass:[NSArray class]]) {
        for (id rawRev in revokedWxids) {
            if (![rawRev isKindOfClass:[NSString class]] || ![rawRev length]) continue;
            NSString *resolved = [self resolvedWxidForWxid:rawRev] ?: rawRev;
            if (!normalized[resolved]) [revokedSet addObject:resolved];
        }
    }
    NSMutableDictionary<NSString *, id> *previousValues = [NSMutableDictionary dictionary];
    BOOL changed = NO;
    for (NSString *wxid in _db.allKeys) {
        if ([wxid hasPrefix:@"__"]) continue;
        NSMutableDictionary *b = _db[wxid];
        if (![b isKindOfClass:[NSMutableDictionary class]]) continue;
        NSString *cur = [b[@"memberShortLink"] isKindOfClass:[NSString class]] ? b[@"memberShortLink"] : nil;
        NSString *next = normalized[wxid];
        BOOL shouldClear = (next == nil) && (complete || [revokedSet containsObject:wxid]);
        if (!next && !shouldClear) continue;
        if ((cur == nil && next == nil) || (cur && next && [cur isEqualToString:next])) continue;
        previousValues[wxid] = cur ?: [NSNull null];
        if (next) b[@"memberShortLink"] = next;
        else [b removeObjectForKey:@"memberShortLink"];
        changed = YES;
    }
    if (!changed) {
        [_lock unlock];
        return YES;
    }
    BOOL wasDirty = self.dirty;
    BOOL saved = [self writeDatabase_unlockedWithNotification:NO];
    if (!saved) {
        NSLog(@"[WeChatPoints] syncMemberShortLinks write failed (complete=%d, count=%lu)",
              (int)complete, (unsigned long)previousValues.count);
        for (NSString *wxid in previousValues) {
            NSMutableDictionary *b = _db[wxid];
            id oldVal = previousValues[wxid];
            if ([oldVal isKindOfClass:[NSString class]]) b[@"memberShortLink"] = oldVal;
            else [b removeObjectForKey:@"memberShortLink"];
        }
        self.dirty = wasDirty;
    }
    [_lock unlock];
    return saved;
}

#pragma mark - 待补发认领码（M-N2/M10）

- (NSString *)pendingClaimPath {
    return [[self dataDirectory] stringByAppendingPathComponent:@"wxpoints_pending_claim.plist"];
}

- (NSMutableArray *)pendingClaimWxids_unlocked {
    NSArray *list = [NSArray arrayWithContentsOfFile:[self pendingClaimPath]];
    return [list isKindOfClass:[NSArray class]] ? [list mutableCopy] : [NSMutableArray array];
}

- (void)markClaimCodePendingForWxid:(NSString *)wxid {
    if (wxid.length == 0) return;
    [_lock lock];
    wxid = [self resolvedWxidForWxid:wxid] ?: wxid;
    NSMutableArray *list = [self pendingClaimWxids_unlocked];
    if (![list containsObject:wxid]) {
        [list addObject:wxid];
        [list writeToFile:[self pendingClaimPath] atomically:YES];
    }
    [_lock unlock];
}

- (void)clearPendingClaimCodeForWxid:(NSString *)wxid {
    if (wxid.length == 0) return;
    [_lock lock];
    wxid = [self resolvedWxidForWxid:wxid] ?: wxid;
    NSMutableArray *list = [self pendingClaimWxids_unlocked];
    if ([list containsObject:wxid]) {
        [list removeObject:wxid];
        [list writeToFile:[self pendingClaimPath] atomically:YES];
    }
    [_lock unlock];
}

- (NSArray<NSString *> *)pendingClaimCodeWxids {
    [_lock lock];
    NSArray *list = [[self pendingClaimWxids_unlocked] copy];
    [_lock unlock];
    return list;
}

/// 本地全部账本记录转同步事件：原事件 + 已撤销流水的反向补偿事件（kind=@"reverse"）。
/// 先摘快照再在锁外组装客户资料，避免锁内调通讯录引起死锁并把每人资料查询降为 O(1)。
- (NSArray<NSDictionary *> *)allSyncEvents {
    [_lock lock];
    NSMutableDictionary<NSString *, NSArray *> *snapshot = [NSMutableDictionary dictionaryWithCapacity:_db.count];
    for (NSString *wxid in [_db allKeys]) {
        NSDictionary *bucket = _db[wxid];
        NSArray *records = bucket[@"records"];
        if ([records isKindOfClass:[NSArray class]] && records.count > 0) {
            snapshot[wxid] = [records copy];
        }
    }
    [_lock unlock];

    NSMutableArray *events = [NSMutableArray array];
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    for (NSString *wxid in snapshot) {
        NSDictionary<NSString *, NSString *> *profile = [self syncProfileForWxid:wxid];
        for (NSDictionary *record in snapshot[wxid]) {
            if (![record isKindOfClass:[NSDictionary class]]) continue;
            if ([record[@"fromCloud"] boolValue]) continue; // 云端下发事件绝不回推
            NSString *recordID = record[@"id"];
            if (![recordID isKindOfClass:[NSString class]] || recordID.length == 0) continue;
            NSInteger delta = [record[@"delta"] integerValue];
            NSInteger meters = [record[@"meters"] integerValue];
            NSString *kind = [record[@"kind"] isKindOfClass:[NSString class]] ? record[@"kind"] : WXMemberCreditKind;
            NSTimeInterval stamp = [record[@"stamp"] doubleValue];
            NSMutableDictionary *ev = [NSMutableDictionary dictionaryWithDictionary:@{
                @"record_id": recordID,
                @"wxid": wxid,
                @"delta": @(delta),
                @"meters": @(meters),
                @"kind": kind,
                @"note": [record[@"note"] isKindOfClass:[NSString class]] ? record[@"note"] : @"",
                @"stamp": @(stamp > 0 ? stamp : now)
            }];
            [ev addEntriesFromDictionary:profile];
            [events addObject:ev];
            if ([record[@"reversed"] boolValue]) {
                NSString *note = [NSString stringWithFormat:@"撤销%@流水", record[@"date"] ?: @""];
                NSTimeInterval revStamp = [record[@"reversedAt"] doubleValue] > 0
                    ? [record[@"reversedAt"] doubleValue]
                    : (stamp > 0 ? stamp + 1 : now);
                NSMutableDictionary *revEv = [NSMutableDictionary dictionaryWithDictionary:@{
                    @"record_id": recordID,
                    @"wxid": wxid,
                    @"delta": @(-delta),
                    @"meters": @(-meters),
                    @"kind": @"reverse",
                    @"note": note,
                    @"stamp": @(revStamp)
                }];
                [revEv addEntriesFromDictionary:profile];
                [events addObject:revEv];
            }
        }
    }
    return events;
}

- (BOOL)hasSeenCloudRecordID:(NSString *)recordID {
    if (![recordID isKindOfClass:[NSString class]] || recordID.length == 0) return NO;
    [_lock lock];
    BOOL seen = [[self cloudSeenIDs_unlocked] containsObject:recordID];
    [_lock unlock];
    return seen;
}

/// 幂等应用云端下发事件（商城兑换扣分 / 周榜奖励 / 荣誉奖励 / 后台调账）。
/// 返回实际新入账的条数。
- (NSUInteger)applyCloudEvents:(NSArray<NSDictionary *> *)events {
    NSUInteger applied = 0;
    [self applyCloudPage:events scope:nil fromCursor:0 throughCursor:0 applied:&applied error:nil];
    return applied;
}

- (NSDictionary<NSString *, NSNumber *> *)readCloudCheckpoints_unlockedValid:(BOOL *)valid {
    NSError *error = nil;
    NSData *data = [NSData dataWithContentsOfFile:[self cloudCheckpointPath] options:0 error:&error];
    BOOL missing = !data && [error.domain isEqualToString:NSCocoaErrorDomain] && error.code == NSFileReadNoSuchFileError;
    if (missing) {
        if (valid) *valid = YES;
        return @{};
    }
    id stored = data ? [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:nil] : nil;
    BOOL ok = WXIsValidCloudCheckpoints(stored, NULL);
    if (valid) *valid = ok;
    return ok ? stored : @{@"unverifiedRestore":@0};
}

- (NSDictionary<NSString *, NSNumber *> *)cloudCheckpoints {
    [_lock lock];
    NSDictionary *checkpoints = [self readCloudCheckpoints_unlockedValid:NULL];
    [_lock unlock];
    return checkpoints;
}

- (BOOL)resetCloudCheckpointsForSourceRebind:(NSError **)error {
    [_lock lock];
    if (WXMemberRecoveryBlocked() || [NSFileManager.defaultManager fileExistsAtPath:[self fileTransactionPath]]) {
        [_lock unlock];
        if (error) *error = WXStoreError(@"本机有未完成的数据恢复事务，暂不能重置拉取游标。");
        return NO;
    }
    BOOL valid = NO;
    NSDictionary *checkpoints = [self readCloudCheckpoints_unlockedValid:&valid];
    if (!valid || checkpoints[@"unverifiedRestore"]) {
        [_lock unlock];
        if (error) *error = WXStoreError(@"当前账本处于未校验恢复保护状态，请先核对账本。");
        return NO;
    }
    NSMutableDictionary<NSString *, NSString *> *previousShortLinks = [NSMutableDictionary dictionary];
    for (NSString *wxid in _db.allKeys) {
        if ([wxid hasPrefix:@"__"]) continue;
        NSMutableDictionary *b = _db[wxid];
        if ([b isKindOfClass:[NSMutableDictionary class]] && [b[@"memberShortLink"] isKindOfClass:[NSString class]]) {
            previousShortLinks[wxid] = b[@"memberShortLink"];
            [b removeObjectForKey:@"memberShortLink"];
        }
    }
    if (previousShortLinks.count) {
        BOOL wasDirty = self.dirty;
        if (![self writeDatabase_unlockedWithNotification:NO]) {
            for (NSString *wxid in previousShortLinks) {
                _db[wxid][@"memberShortLink"] = previousShortLinks[wxid];
            }
            self.dirty = wasDirty;
            [_lock unlock];
            if (error) *error = WXStoreError(@"清理旧来源短链缓存失败，已中止重置拉取游标。");
            return NO;
        }
    }
    NSString *path = [self cloudCheckpointPath];
    if ([NSFileManager.defaultManager fileExistsAtPath:path]) {
        NSError *rmErr = nil;
        if (![NSFileManager.defaultManager removeItemAtPath:path error:&rmErr]) {
            [_lock unlock];
            if (error) *error = rmErr ?: WXStoreError(@"无法重置本机云端拉取游标文件。");
            return NO;
        }
    }
    [self appendOpLog_unlocked:@"重置拉取游标" detail:@"已切换同步来源或重绑游标（保留已入账去重集合）"];
    [_lock unlock];
    return YES;
}

- (BOOL)applyCloudPage:(NSArray<NSDictionary *> *)events scope:(NSString *)scope
           fromCursor:(long long)cursor throughCursor:(long long)nextCursor
              applied:(NSUInteger *)applied error:(NSError **)error {
    if (applied) *applied = 0;
    if (WXMemberRecoveryBlocked() || ![events isKindOfClass:NSArray.class] || nextCursor < cursor) {
        if (error) *error = WXStoreError(@"云端返回的流水或游标无效，未推进同步进度。");
        return NO;
    }
    [_lock lock];
    NSMutableOrderedSet<NSString *> *seen = [[self cloudSeenIDs_unlocked] mutableCopy];
    if (!seen) {
        [_lock unlock];
        if (error) *error = WXStoreError(@"本机云端去重记录损坏，已暂停同步。请先核对账本。");
        return NO;
    }
    NSMutableDictionary *checkpoints = [[self cloudCheckpoints] mutableCopy];
    if (scope.length && ((checkpoints[scope] && [checkpoints[scope] longLongValue] != cursor) ||
        (checkpoints.count && !checkpoints[scope]))) {
        [_lock unlock];
        if (error) *error = WXStoreError(@"同步来源或账本游标已变化，请核对配置后重新同步。");
        return NO;
    }
    long long lastID = cursor;
    for (id event in events) {
        if (![event isKindOfClass:NSDictionary.class] || ![event[@"record_id"] isKindOfClass:NSString.class] ||
            ![event[@"record_id"] length] || ![event[@"wxid"] isKindOfClass:NSString.class] ||
            ![event[@"wxid"] length] || !WXCloudInteger(event[@"delta"]) ||
            (event[@"meters"] && !WXCloudInteger(event[@"meters"])) ||
            (event[@"stamp"] && !WXBackupMatches(event[@"stamp"], NSNumber.class, 0)) ||
            (event[@"created_at"] && !WXBackupMatches(event[@"created_at"], NSNumber.class, 0)) ||
            (scope.length && (!WXCloudInteger(event[@"id"]) || [event[@"id"] longLongValue] <= lastID))) {
            [_lock unlock];
            if (error) *error = WXStoreError(@"云端流水校验失败，未推进同步进度。");
            return NO;
        }
        if (scope.length) lastID = [event[@"id"] longLongValue];
    }
    if (scope.length && lastID != nextCursor) {
        [_lock unlock];
        if (error) *error = WXStoreError(@"云端流水与游标不一致，未推进同步进度。");
        return NO;
    }
    if ([NSFileManager.defaultManager fileExistsAtPath:[self fileTransactionPath]]) {
        [_lock unlock];
        if (error) *error = WXStoreError(@"本机还有未完成的恢复，已暂停拉取。");
        return NO;
    }
    NSDateFormatter *fmt = WXStoreDateFormatter(@"yyyy-MM-dd HH:mm:ss");
    NSUInteger appliedCount = 0;
    BOOL seenDirty = NO;
    NSDictionary *dbBackup = CFBridgingRelease(CFPropertyListCreateDeepCopy(NULL, (__bridge CFPropertyListRef)_db, kCFPropertyListMutableContainers));
    if (!dbBackup) { [_lock unlock]; if (error) *error = WXStoreError(@"无法取得账本快照。"); return NO; }
    BOOL wasDirty = self.dirty;

    for (id rawItem in events) {
        if (![rawItem isKindOfClass:[NSDictionary class]]) continue;
        NSDictionary *ev = rawItem;
        NSString *recordID = [ev[@"record_id"] isKindOfClass:[NSString class]] ? ev[@"record_id"] : @"";
        NSString *rawWxid = [ev[@"wxid"] isKindOfClass:[NSString class]] ? ev[@"wxid"] : @"";
        if (recordID.length == 0 || rawWxid.length == 0) continue;
        if ([seen containsObject:recordID]) continue;

        NSString *wxid = [self resolvedWxidForWxid:rawWxid] ?: rawWxid;
        NSMutableDictionary *bucket = _db[wxid];
        NSInteger delta = [ev[@"delta"] integerValue];
        NSInteger meters = [ev[@"meters"] integerValue];
        // A lottery credit must not recreate a deleted customer between two debits.
        // On return, complete history includes even the rows skipped at this cursor.
        BOOL remoteAdjustment = [ev[@"rep"] isEqual:@"mall"] || [ev[@"rep"] isEqual:@"admin"];
        BOOL noLedger = ![bucket[@"records"] count] && ![bucket[@"points"] integerValue] && ![bucket[@"meters"] integerValue];
        if ((!bucket && delta <= 0 && meters <= 0) || (remoteAdjustment && noLedger)) {
            [seen addObject:recordID];
            seenDirty = YES;
            continue;
        }
        if (!bucket) {
            bucket = [self bucketForWxid:wxid create:YES];
        }
        if (!bucket) continue;

        // 二重去重：若 bucket.records 里已存在相同 id，也不再重复叠加
        NSArray *existingRecs = [bucket[@"records"] isKindOfClass:[NSArray class]] ? bucket[@"records"] : @[];
        BOOL dupInBucket = NO;
        for (NSDictionary *rec in existingRecs) {
            if ([rec isKindOfClass:[NSDictionary class]] && [rec[@"id"] isEqualToString:recordID]) {
                dupInBucket = YES;
                break;
            }
        }
        if (dupInBucket) {
            [seen addObject:recordID];
            seenDirty = YES;
            continue;
        }

        NSString *rawKind = [ev[@"kind"] isKindOfClass:[NSString class]] ? ev[@"kind"] : @"credit";
        NSString *mappedKind = [rawKind isEqualToString:@"redeem"] ? WXMemberRedemptionKind : rawKind;
        BOOL isRedeem = [mappedKind isEqualToString:WXMemberRedemptionKind];
        NSString *note = [ev[@"note"] isKindOfClass:[NSString class]] ? ev[@"note"] : @"";
        if (note.length == 0) {
            if (isRedeem) note = @"商城礼品兑换";
            else if ([rawKind isEqualToString:@"reward"]) note = @"月榜积分奖励";
            else if ([rawKind isEqualToString:@"honor"]) note = @"荣誉奖励";
            else if ([rawKind isEqualToString:@"admin"]) note = @"后台调账";
            else note = @"云端同步";
        }
        NSString *rep = [ev[@"rep"] isKindOfClass:[NSString class]] ? ev[@"rep"] : @"cloud";
        NSTimeInterval ts = [ev[@"created_at"] doubleValue] > 0 ? [ev[@"created_at"] doubleValue]
            : ([ev[@"stamp"] doubleValue] > 0 ? [ev[@"stamp"] doubleValue] : [[NSDate date] timeIntervalSince1970]);
        NSString *dateStr = [fmt stringFromDate:[NSDate dateWithTimeIntervalSince1970:ts]] ?: [self nowString];

        NSInteger newPoints, newMeters;
        if (__builtin_add_overflow([bucket[@"points"] integerValue], delta, &newPoints) ||
            __builtin_add_overflow([bucket[@"meters"] integerValue], meters, &newMeters)) {
            [_db setDictionary:dbBackup];
            self.dirty = wasDirty;
            [_lock unlock];
            if (error) *error = WXStoreError(@"云端流水将导致本机余额超出范围，未应用本页数据。");
            return NO;
        }
        bucket[@"points"] = @(newPoints);
        bucket[@"meters"] = @(newMeters);
        if (isRedeem) {
            bucket[@"redemptionCount"] = @([bucket[@"redemptionCount"] unsignedIntegerValue] + 1);
        }

        NSMutableArray *recs = [existingRecs mutableCopy];
        NSDictionary *record = @{
            @"id": recordID,
            @"date": dateStr,
            @"delta": @(delta),
            @"meters": @(meters),
            @"kind": mappedKind,
            @"note": note,
            @"raw": [NSString stringWithFormat:@"cloud:%@", rep],
            @"stamp": @(ts),
            @"fromCloud": @YES,
            @"cloudRep": rep
        };
        [recs insertObject:record atIndex:0];
        [recs sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
            double sa = [a[@"stamp"] doubleValue];
            double sb = [b[@"stamp"] doubleValue];
            if (sa > 0 && sb > 0 && sa != sb) return sb > sa ? NSOrderedDescending : NSOrderedAscending;
            return [(b[@"date"] ?: @"") compare:(a[@"date"] ?: @"")];
        }];
        // Keep the records until a later local write archives overflow. A CSV append cannot roll back with this page.
        bucket[@"records"] = recs;
        [seen addObject:recordID];
        seenDirty = YES;
        appliedCount++;

    }

    NSMutableDictionary *writes = [NSMutableDictionary dictionary];
    if (appliedCount > 0) writes[[self plistPath]] = WXStorePlist(_db) ?: NSNull.null;
    if (seenDirty) writes[[self cloudSeenPath]] = WXStorePlist(seen.array) ?: NSNull.null;
    if (scope.length && ![checkpoints[scope] isEqual:@(nextCursor)]) {
        checkpoints[scope] = @(nextCursor);
        writes[[self cloudCheckpointPath]] = WXStorePlist(checkpoints) ?: NSNull.null;
    }
    if (writes.count) {
        BOOL saved = [self commitFiles_unlocked:writes.allKeys preferences:@[] apply:^BOOL{
            for (NSString *path in writes) {
                NSData *data = writes[path];
                if (![data isKindOfClass:NSData.class] || ![data writeToFile:path options:NSDataWritingAtomic error:nil]) return NO;
            }
            return YES;
        } error:error];
        if (!saved) {
            [_db setDictionary:dbBackup];
            self.dirty = wasDirty;
            [_lock unlock];
            return NO;
        }
    }
    if (seenDirty) self.cloudSeenIDs = seen;
    if (appliedCount > 0) {
        self.dirty = NO;
        [self ledgerChanged_unlocked];
        [self publishLedgerChange_unlocked];
        [self appendOpLog_unlocked:@"云端同步入账" detail:[NSString stringWithFormat:@"%lu 条流水", (unsigned long)appliedCount]];
    }
    [_lock unlock];
    if (appliedCount > 0) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [[NSNotificationCenter defaultCenter] postNotificationName:WXPointsDidPullCloudNotification
                                                                object:nil
                                                              userInfo:@{ @"count": @(appliedCount) }];
        });
    }
    if (applied) *applied = appliedCount;
    return YES;
}

- (NSArray<NSString *> *)customersNeedingHistory {
    [_lock lock];
    NSMutableArray *ids = [NSMutableArray array];
    for (NSString *key in _db) {
        NSDictionary *bucket = _db[key];
        if (![key hasPrefix:@"__"] && [bucket[@"records"] count] &&
            ![bucket[@"historyChecked"] boolValue] && !bucket[@"archivedLastPurchaseStamp"] &&
            [bucket[@"records"] count] <= 500) [ids addObject:key];
    }
    [_lock unlock];
    return ids;
}

// A seen ID can belong to a skipped debit or a deleted bucket. For a complete
// snapshot use the actual local records, not the incremental pull's seen set.
- (BOOL)restoreCustomerHistory:(NSDictionary *)history scope:(NSString *)scope
                         added:(NSUInteger *)added error:(NSError **)error {
    if (added) *added = 0;
    if (error) *error = WXStoreError(@"客户流水合计不一致，已保留本机账本。请先同步待传流水，再核对历史。");
    if (![history isKindOfClass:NSDictionary.class]) return NO;
    NSString *wxid = history[@"wxid"];
    NSArray *events = history[@"events"];
    if (![wxid isKindOfClass:NSString.class] || !wxid.length || !scope.length ||
        ![events isKindOfClass:NSArray.class] || !events.count || events.count > 500 ||
        !WXCloudInteger(history[@"points"]) || !WXCloudInteger(history[@"meters"])) return NO;
    [_lock lock];
    @try {
        if (WXMemberRecoveryBlocked() || ![self cloudCheckpoints][scope] ||
            [NSFileManager.defaultManager fileExistsAtPath:[self fileTransactionPath]]) return NO;
        NSDictionary *original = _db[wxid];
        if (!original || [original[@"historyChecked"] boolValue] || ![original[@"records"] count]) {
            if (error) *error = nil;
            return YES;
        }
        if (original[@"archivedLastPurchaseStamp"] || [original[@"records"] count] > 500) return NO;
        NSMutableDictionary *local = [NSMutableDictionary dictionary];
        NSMutableArray *records = [original[@"records"] mutableCopy];
        NSInteger points = 0, meters = 0;
        for (NSDictionary *row in records) {
            NSString *rid = row[@"id"];
            if (![rid isKindOfClass:NSString.class] || !rid.length || local[rid]) return NO;
            local[rid] = row;
            if ([row[@"reversed"] boolValue]) continue;
            if (__builtin_add_overflow(points, [row[@"delta"] integerValue], &points) ||
                __builtin_add_overflow(meters, [row[@"meters"] integerValue], &meters)) return NO;
        }
        // A mismatch can mean archived rows or a carry-over balance. Never add
        // those rows a second time, even if their IDs are no longer in memory.
        if (points != [original[@"points"] integerValue] || meters != [original[@"meters"] integerValue]) return NO;
        NSMutableSet *received = [NSMutableSet set];
        NSMutableArray *missing = [NSMutableArray array];
        NSDateFormatter *fmt = WXStoreDateFormatter(@"yyyy-MM-dd HH:mm:ss");
        NSUInteger redemptions = [original[@"redemptionCount"] unsignedIntegerValue];
        for (NSDictionary *ev in events) {
            if (![ev isKindOfClass:NSDictionary.class]) return NO;
            NSString *rid = ev[@"record_id"], *kind = ev[@"kind"], *rep = ev[@"rep"];
            if (![rid isKindOfClass:NSString.class] || !rid.length || [received containsObject:rid] ||
                ![kind isKindOfClass:NSString.class] || !kind.length || [kind isEqual:@"reverse"] ||
                ![rep isKindOfClass:NSString.class] || ![ev[@"note"] isKindOfClass:NSString.class] ||
                !WXCloudInteger(ev[@"delta"]) || !WXCloudInteger(ev[@"meters"]) ||
                !WXCloudInteger(ev[@"created_at"]) || [ev[@"created_at"] longLongValue] <= 0 ||
                [ev[@"created_at"] longLongValue] > 253402300799LL) return NO;
            [received addObject:rid];
            if ([kind isEqual:@"redeem"]) kind = WXMemberRedemptionKind;
            NSDictionary *row = local[rid];
            if (row) {
                if ([row[@"reversed"] boolValue] || ![row[@"delta"] isEqual:ev[@"delta"]] ||
                    [row[@"meters"] integerValue] != [ev[@"meters"] integerValue] ||
                    (row[@"kind"] && ![row[@"kind"] isEqual:kind])) return NO;
                continue;
            }
            if (__builtin_add_overflow(points, [ev[@"delta"] integerValue], &points) ||
                __builtin_add_overflow(meters, [ev[@"meters"] integerValue], &meters)) return NO;
            if ([kind isEqual:WXMemberRedemptionKind]) redemptions++;
            NSDate *date = [NSDate dateWithTimeIntervalSince1970:[ev[@"created_at"] doubleValue]];
            [missing addObject:@{@"id":rid, @"date":[fmt stringFromDate:date], @"stamp":ev[@"created_at"],
                @"kind":kind, @"delta":ev[@"delta"], @"meters":ev[@"meters"], @"note":ev[@"note"],
                @"raw":@"cloud:history", @"fromCloud":@YES, @"cloudRep":rep}];
        }
        for (NSString *rid in local) {
            if (![local[rid][@"reversed"] boolValue] && ![received containsObject:rid]) return NO;
        }
        if (points != [history[@"points"] integerValue] || meters != [history[@"meters"] integerValue]) return NO;
        if (missing.count) {
            for (NSString *other in _db) {
                if ([other isEqual:wxid]) continue;
                for (NSDictionary *row in _db[other][@"records"])
                    if (row[@"id"] && [received containsObject:row[@"id"]]) return NO;
            }
            if (![self backup_unlocked]) return NO;
            [records addObjectsFromArray:missing];
            [records sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
                return [b[@"stamp"] compare:a[@"stamp"]];
            }];
        }
        NSMutableDictionary *updated = [original mutableCopy];
        updated[@"historyChecked"] = @YES;
        updated[@"records"] = records;
        updated[@"points"] = @(points);
        updated[@"meters"] = @(meters);
        updated[@"redemptionCount"] = @(redemptions);
        NSMutableOrderedSet *seen = [[self cloudSeenIDs_unlocked] mutableCopy];
        if (!seen) return NO;
        for (NSDictionary *row in missing) [seen addObject:row[@"id"]];
        NSMutableDictionary *db = [_db mutableCopy];
        db[wxid] = updated;
        NSString *path = [self plistPath], *seenPath = [self cloudSeenPath];
        NSData *ledgerData = WXStorePlist(db), *seenData = WXStorePlist(seen.array);
        if (!ledgerData || !seenData || ![self commitFiles_unlocked:@[path,seenPath] preferences:@[] apply:^BOOL{
            return [ledgerData writeToFile:path options:NSDataWritingAtomic error:nil] &&
                   [seenData writeToFile:seenPath options:NSDataWritingAtomic error:nil];
        } error:error]) return NO;
        _db[wxid] = updated;
        self.cloudSeenIDs = seen;
        self.dirty = NO;
        if (missing.count) {
            [self ledgerChanged_unlocked];
            [self publishLedgerChange_unlocked];
            [self appendOpLog_unlocked:@"接回客户历史" detail:[NSString stringWithFormat:@"已补齐 %lu 条流水", (unsigned long)missing.count]];
        }
        if (added) *added = missing.count;
        if (error) *error = nil;
        return YES;
    } @finally {
        [_lock unlock];
    }
}

- (void)setQueryAllowed:(BOOL)allowed forWxid:(NSString *)wxid {
    if (wxid.length == 0) return;
    [_lock lock];
    wxid = [self resolvedWxidForWxid:wxid];
    NSMutableDictionary *b = [self bucketForWxid:wxid create:YES];
    if (b) {
        b[@"queryAllowed"] = @(allowed);
        [self flushAsyncDebounced_unlocked];
    }
    [_lock unlock];
}

#if WX_SMOKE_TEST
static NSInteger WXSmokeOrderFailureStep;
+ (void)failOrderWriteAfterStepForSmoke:(NSInteger)step { WXSmokeOrderFailureStep = step; }
#endif

static BOOL WXOrderWriteMayContinue(NSInteger step) {
#if WX_SMOKE_TEST
    return WXSmokeOrderFailureStep != step;
#else
    return YES;
#endif
}

- (NSString *)orderStatePath {
    return [WXOrderStore filePathInDirectory:[self dataDirectory]];
}

- (NSDictionary *)orderSnapshot {
    [_lock lock];
    NSDictionary *snapshot = [WXOrderStore readStateAtPath:[self orderStatePath] error:nil];
    [_lock unlock];
    return snapshot;
}

- (BOOL)saveOrderParameters:(NSDictionary *)parameters error:(NSError **)error {
    if (![WXOrderStore validParameters:parameters]) {
        if (error) *error = WXOrderFailure(@"订单参数格式有误。");
        return NO;
    }
    [_lock lock];
    BOOL saved = [self commitFiles_unlocked:@[] preferences:@[WXOrderParamsPreference] apply:^BOOL{
        [NSUserDefaults.standardUserDefaults setObject:parameters forKey:WXOrderParamsPreference];
        return [NSUserDefaults.standardUserDefaults synchronize];
    } error:error];
    [_lock unlock];
    return saved;
}

- (BOOL)commitOrderForCustomer:(NSString *)wxid mutation:(WXOrderMutation)mutation error:(NSError **)error {
    [_lock lock];
    WXFreightStore *freight = WXFreightStore.shared;
    __block NSMutableArray *outgoingEvents = [NSMutableArray array];
    __block BOOL freightChanged = NO;
    BOOL saved;
    @synchronized (freight) {
        saved = [self commitOrder_unlockedForCustomer:[self resolvedWxidForWxid:wxid]
            mutation:mutation events:outgoingEvents freightChanged:&freightChanged error:error];
    }
    if (saved && outgoingEvents.count) {
        self.dirty = NO;
        [self ledgerChanged_unlocked];
        [self publishLedgerChange_unlocked];
    }
    [_lock unlock];
    if (saved && freightChanged) [freight notifyDidChange];
    if (saved && outgoingEvents.count) dispatch_async(dispatch_get_main_queue(), ^{
        NSMutableArray *payload = [NSMutableArray array];
        for (NSDictionary *event in outgoingEvents) {
            [payload addObject:[self syncEventDictionaryWithRecordID:event[@"record_id"] wxid:event[@"wxid"]
                delta:[event[@"delta"] integerValue] meters:[event[@"meters"] integerValue]
                kind:event[@"kind"] note:event[@"note"] stamp:[event[@"stamp"] doubleValue]]];
        }
        [WXSyncService.sharedService pushEvents:payload completion:nil];
    });
    return saved;
}

- (BOOL)commitOrder_unlockedForCustomer:(NSString *)wxid mutation:(WXOrderMutation)mutation
        events:(NSMutableArray *)outgoing freightChanged:(BOOL *)freightChanged error:(NSError **)error {
    NSError *failure = nil;
    if (WXMemberRecoveryBlocked()) {
        if (error) *error = WXOrderFailure(@"账本尚待恢复，未执行订单操作。");
        return NO;
    }
    NSString *orderPath = [self orderStatePath];
    NSMutableDictionary *state = [WXOrderStore readStateAtPath:orderPath error:&failure];
    if (!state) { if (error) *error = failure; return NO; }
    NSDictionary *plan = mutation(state, wxid ?: @"", [_db[wxid ?: @""][@"points"] integerValue], &failure);
    if (!plan) { if (error) *error = failure ?: WXOrderFailure(@"订单已变更，请重新打开。"); return NO; }
    if ([plan[@"unchanged"] boolValue]) return YES;

    NSArray *events = plan[@"events"];
    NSString *refund = plan[@"refund"], *operation = plan[@"operation"];
    NSInteger debit = [plan[@"debit"] integerValue];
    *freightChanged = refund.length || debit > 0;
    NSMutableDictionary *previous = [_db[wxid ?: @""] mutableCopy];
    NSMutableDictionary *queued = events.count ? [[self pendingTransactionSyncOperations] mutableCopy] : nil;
    if ((events.count && (!wxid.length || !queued)) || ![WXOrderStore validateBackupState:state]) {
        if (error) *error = WXOrderFailure(@"订单数据或待同步队列异常，未执行入账。");
        return NO;
    }
    NSMutableDictionary *bucket = events.count ? [self bucketForWxid:wxid create:YES] : nil;
    if (bucket) {
        NSMutableArray *records = [bucket[@"records"] mutableCopy] ?: [NSMutableArray array];
        NSInteger balance = [bucket[@"points"] integerValue], currentMeters = [bucket[@"meters"] integerValue];
        NSTimeInterval stamp = [NSDate.date timeIntervalSince1970];
        for (NSDictionary *event in events) {
            NSString *recordID = event[@"record_id"];
            NSInteger delta = [event[@"delta"] integerValue], meters = [event[@"meters"] integerValue];
            NSInteger updated = 0, updatedMeters = 0;
            if (__builtin_add_overflow(balance, delta, &updated) ||
                __builtin_add_overflow(currentMeters, meters, &updatedMeters) || updatedMeters < 0 || queued[recordID]) {
                if (previous) _db[wxid] = previous; else [_db removeObjectForKey:wxid];
                if (error) *error = WXOrderFailure(@"累计采购不足、余额超出范围或订单已入账。");
                return NO;
            }
            NSMutableDictionary *pending = [event mutableCopy];
            pending[@"wxid"] = wxid;
            pending[@"stamp"] = @(stamp);
            [pending removeObjectForKey:@"order_id"];
            queued[recordID] = pending;
            [outgoing addObject:pending];
            [records insertObject:@{@"date":[self nowString], @"stamp":@(stamp), @"id":recordID,
                @"order_id":event[@"order_id"], @"meters":@(meters), @"delta":@(delta), @"kind":event[@"kind"],
                @"note":event[@"note"], @"raw":@"sales_order"} atIndex:0];
            balance = updated;
            currentMeters = updatedMeters;
        }
        bucket[@"points"] = @(balance);
        bucket[@"meters"] = @(currentMeters);
        bucket[@"records"] = records;
    }

    WXFreightStore *freight = WXFreightStore.shared;
    NSData *orderData = WXStorePlist(state);
    NSString *dbPath = [self plistPath], *syncPath = [self transactionSyncPath];
    NSData *db = bucket ? WXStorePlist(_db) : nil, *sync = bucket ? WXStorePlist(queued) : nil;
    NSMutableArray *paths = [NSMutableArray arrayWithObject:orderPath];
    if (bucket) [paths addObjectsFromArray:@[dbPath,syncPath]];
    if (*freightChanged) [paths addObject:[freight storeFilePath]];
    __block NSString *freightError;
    NSDate *now = NSDate.date;
    BOOL saved = orderData && (!events.count || (bucket && db && sync)) &&
        [self commitFiles_unlocked:paths preferences:@[] apply:^BOOL{
            if (refund.length && ![freight refundOrderDebit:refund customer:wxid at:now]) {
                freightError = @"无法退回原运费抵扣，订单未变更。";
                return NO;
            }
            if (debit > 0) {
                NSDictionary *result = [freight applyOrderDebitCents:debit customer:wxid note:@"订单运费抵扣"
                    operation:operation at:now];
                freightError = result[@"error"];
                if (!result[@"entry"] || [result[@"duplicate"] boolValue]) return NO;
            }
            return WXOrderWriteMayContinue(1) && [orderData writeToFile:orderPath options:NSDataWritingAtomic error:nil] &&
                WXOrderWriteMayContinue(2) && (!bucket || ([db writeToFile:dbPath options:NSDataWritingAtomic error:nil] &&
                WXOrderWriteMayContinue(3) && [sync writeToFile:syncPath options:NSDataWritingAtomic error:nil] &&
                WXOrderWriteMayContinue(4)));
        } error:error];
    if (!saved) {
        if (bucket) {
            if (previous) _db[wxid] = previous; else [_db removeObjectForKey:wxid];
        }
        if (error && freightError && ![NSFileManager.defaultManager fileExistsAtPath:[self fileTransactionPath]]) {
            *error = WXOrderFailure(freightError);
        }
    }
    return saved;
}

- (BOOL)mergeWxid:(NSString *)sourceWxid intoWxid:(NSString *)targetWxid {
    if (sourceWxid.length == 0 || targetWxid.length == 0 ||
        [sourceWxid isEqualToString:targetWxid]) return NO;
    [_lock lock];
    NSMutableDictionary *src = _db[sourceWxid];
    if (!src) { [_lock unlock]; return NO; }
    NSString *orderPath = [self orderStatePath];
    NSMutableDictionary *orders = [WXOrderStore readStateAtPath:orderPath error:nil];
    if (!orders) { [_lock unlock]; return NO; }
    BOOL movedOrders = NO;
    for (NSDictionary *order in [orders[@"orders"] allValues]) {
        if ([order[@"wxid"] isEqual:sourceWxid]) { movedOrders = YES; break; }
    }
    NSData *originalLedger = movedOrders ? WXStorePlist(_db) : nil;
    [WXOrderStore migrateState:orders from:sourceWxid to:targetWxid];
    NSData *orderData = WXStorePlist(orders);
    if (!orderData) { [_lock unlock]; return NO; }
    NSMutableDictionary *oldTarget = [_db[targetWxid] mutableCopy];
    BOOL wasDirty = self.dirty;
    if (![self backup_unlocked]) { [_lock unlock]; return NO; }
    NSMutableDictionary *dst = [self bucketForWxid:targetWxid create:YES];
    if (!dst) { [_lock unlock]; return NO; }

    NSInteger srcPts = [src[@"points"] integerValue];
    NSInteger dstPts = [dst[@"points"] integerValue];
    NSInteger srcMet = [src[@"meters"] integerValue];
    NSInteger dstMet = [dst[@"meters"] integerValue];
    dst[@"points"] = @(srcPts + dstPts);
    dst[@"meters"] = @(srcMet + dstMet);
    dst[@"referralCount"] = @([src[@"referralCount"] unsignedIntegerValue] + [dst[@"referralCount"] unsignedIntegerValue]);
    dst[@"redemptionCount"] = @([src[@"redemptionCount"] unsignedIntegerValue] +
                               [dst[@"redemptionCount"] unsignedIntegerValue]);

    // 备注/专链/标签：目标为空才用源的，不覆盖老板已设好的
    if (![dst[@"alias"] isKindOfClass:[NSString class]] || [dst[@"alias"] length] == 0) {
        dst[@"alias"] = src[@"alias"] ?: @"";
    }
    if (![dst[@"memberLinkToken"] isKindOfClass:[NSString class]] || [dst[@"memberLinkToken"] length] == 0) {
        if ([src[@"memberLinkToken"] isKindOfClass:[NSString class]] && [src[@"memberLinkToken"] length] > 0) {
            dst[@"memberLinkToken"] = src[@"memberLinkToken"];
            if (src[@"memberLinkCreatedAt"]) dst[@"memberLinkCreatedAt"] = src[@"memberLinkCreatedAt"];
        }
    }
    if (![[self class] isValidMemberShortLink:dst[@"memberShortLink"]] &&
        [[self class] isValidMemberShortLink:src[@"memberShortLink"]]) {
        dst[@"memberShortLink"] = src[@"memberShortLink"];
    }
    NSDictionary *sourceShipping = [self shippingForWxid:sourceWxid];
    NSMutableDictionary *targetShipping = [[self shippingForWxid:targetWxid] mutableCopy];
    if (![targetShipping[@"address"] length] && [sourceShipping[@"address"] length]) {
        for (NSString *key in @[@"address", @"province", @"city", @"recipient", @"phone"])
            targetShipping[key] = sourceShipping[key] ?: @"";
    }
    if (![targetShipping[@"method"] length]) targetShipping[@"method"] = sourceShipping[@"method"];
    for (NSString *key in @[@"express", @"logistics"]) {
        if (![targetShipping[key] length]) targetShipping[key] = sourceShipping[key];
    }
    if (targetShipping.count) dst[@"shipping"] = [targetShipping copy];
    NSMutableArray *tags = [dst[@"tags"] mutableCopy] ?: [NSMutableArray array];
    for (NSString *t in (src[@"tags"] ?: @[])) {
        if (![tags containsObject:t]) [tags addObject:t];
    }
    dst[@"tags"] = tags;
    dst[@"queryAllowed"] = @([dst[@"queryAllowed"] boolValue] || [src[@"queryAllowed"] boolValue]);

    // 流水：按日期归并，保留最新 500 条
    NSMutableArray *merged = [NSMutableArray array];
    [merged addObjectsFromArray:(dst[@"records"] ?: @[])];
    [merged addObjectsFromArray:(src[@"records"] ?: @[])];
    [merged sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        double sa = [a[@"stamp"] doubleValue];
        double sb = [b[@"stamp"] doubleValue];
        if (sa > 0 && sb > 0 && sa != sb) return sb > sa ? NSOrderedDescending : NSOrderedAscending;
        NSString *da = [a[@"date"] isKindOfClass:[NSString class]] ? a[@"date"] : @"";
        NSString *dbDate = [b[@"date"] isKindOfClass:[NSString class]] ? b[@"date"] : @"";
        return [dbDate compare:da];
    }];
    dst[@"records"] = merged;

    [_db removeObjectForKey:sourceWxid];

    // 记录旧号 -> 新号：客户若还用旧 wxid 发查询，授权/数据仍指向合并后的客户。
    // 之后再把所有原本指向 source 的映射改为指向 target，避免链式查找断在中间。
    NSDictionary *oldMap = [[self mergedMap_unlocked] copy];
    NSMutableDictionary *map = [oldMap mutableCopy];
    map[sourceWxid] = targetWxid;
    for (NSString *k in [map allKeys]) {
        if ([map[k] isEqualToString:sourceWxid]) map[k] = targetWxid;
    }
    NSMutableArray *claims = [self pendingClaimWxids_unlocked];
    [claims removeObject:sourceWxid];
    NSString *operation = [NSString stringWithFormat:@"merge:%@", sourceWxid];
    NSMutableDictionary *outgoing = [[self pendingTransactionSyncOperations] mutableCopy];
    NSMutableDictionary *merge = [@{@"source_wxid":sourceWxid, @"target_wxid":targetWxid} mutableCopy];
    outgoing[operation] = merge;
    WXFreightStore *freight = WXFreightStore.shared;
    NSData *dbData = WXStorePlist(_db), *mapData = WXStorePlist(map), *claimData = WXStorePlist(claims);
    NSString *dbPath = [self plistPath], *mapPath = [self mergedMapPath], *claimPath = [self pendingClaimPath], *syncPath = [self transactionSyncPath];
    NSArray *guardedPaths = @[dbPath, mapPath, claimPath, orderPath, freight.storeFilePath];
    BOOL saved;
    @synchronized (freight) {
        NSMutableDictionary *before = movedOrders ? [WXStoreFileUndo(guardedPaths) mutableCopy] : nil;
        if (before && originalLedger) before[dbPath] = @{@"data":originalLedger};
        saved = dbData && mapData && claimData && outgoing && (!movedOrders || (before && originalLedger)) &&
            [self commitFiles_unlocked:[guardedPaths arrayByAddingObject:syncPath] preferences:@[] apply:^BOOL{
                if (![freight mergeCustomer:sourceWxid intoCustomer:targetWxid notify:NO] ||
                    ![orderData writeToFile:orderPath options:NSDataWritingAtomic error:nil] ||
                    ![mapData writeToFile:mapPath options:NSDataWritingAtomic error:nil] ||
                    ![claimData writeToFile:claimPath options:NSDataWritingAtomic error:nil] ||
                    ![dbData writeToFile:dbPath options:NSDataWritingAtomic error:nil]) return NO;
                if (movedOrders) {
                    NSDictionary *current = WXStoreFileUndo(guardedPaths);
                    if (!current) return NO;
                    NSMutableDictionary *digests = [NSMutableDictionary dictionary];
                    for (NSString *path in guardedPaths) {
                        NSData *bytes = current[path][@"data"];
                        NSData *digest = WXStoreDigest(bytes);
                        if (bytes && !digest) return NO;
                        digests[path] = digest ?: [NSData data];
                    }
                    merge[@"rollback"] = @{@"before":before, @"after":digests};
                }
                return [WXStorePlist(outgoing) writeToFile:syncPath options:NSDataWritingAtomic error:nil];
            } error:nil];
    }
    if (!saved) {
        _db[sourceWxid] = src;
        if (oldTarget) _db[targetWxid] = oldTarget; else [_db removeObjectForKey:targetWxid];
        self.dirty = wasDirty;
        [_lock unlock];
        return NO;
    }
    self.mergedMap = map;
    self.dirty = NO;
    [self ledgerChanged_unlocked];
    [self publishLedgerChange_unlocked];
    [self appendOpLog_unlocked:@"合并客户"
                       detail:[NSString stringWithFormat:@"%@ -> %@ (合计 %ld分/%ld米)",
                                sourceWxid, targetWxid, (long)(srcPts + dstPts), (long)(srcMet + dstMet)]];
    [_lock unlock];
    [freight notifyDidChange];
    // 同步（H5）：在释放 _lock 后调用后端合并接口，防止锁重入。
    if (movedOrders) {
        if ([WXSyncService.sharedService hasRepKey]) [WXSyncService.sharedService syncNowWithCompletion:nil];
    } else {
        [WXSyncService.sharedService pushMergeFromWxid:sourceWxid toWxid:targetWxid completion:nil];
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:WXMemberCustomerDidMergeNotification
            object:self userInfo:@{sourceWxid: targetWxid}];
    });
    return YES;
}

- (BOOL)rollbackOrderCustomerMergeFrom:(NSString *)sourceWxid to:(NSString *)targetWxid {
    [_lock lock];
    WXFreightStore *freight = WXFreightStore.shared;
    BOOL restored;
    @synchronized (freight) {
        restored = [self rollbackOrderCustomerMerge_unlockedFrom:sourceWxid to:targetWxid];
    }
    [_lock unlock];
    if (restored) [freight notifyDidChange];
    return restored;
}

- (BOOL)rollbackOrderCustomerMerge_unlockedFrom:(NSString *)sourceWxid to:(NSString *)targetWxid {
    NSString *operation = [@"merge:" stringByAppendingString:sourceWxid];
    NSMutableDictionary *pending = [[self pendingTransactionSyncOperations] mutableCopy];
    NSDictionary *entry = pending[operation];
    NSDictionary *rollback = entry[@"rollback"];
    if (![entry[@"target_wxid"] isEqual:targetWxid] || ![rollback isKindOfClass:NSDictionary.class] ||
        self.dirty || WXMemberRecoveryBlocked()) return NO;

    NSString *dbPath = [self plistPath], *mapPath = [self mergedMapPath], *syncPath = [self transactionSyncPath];
    NSArray *paths = @[dbPath,mapPath,[self pendingClaimPath],[self orderStatePath],WXFreightStore.shared.storeFilePath];
    NSDictionary *before = rollback[@"before"], *after = rollback[@"after"];
    NSDictionary *disk = WXStoreFileUndo(paths);
    if (!disk || ![before isKindOfClass:NSDictionary.class] || ![after isKindOfClass:NSDictionary.class] ||
        before.count != paths.count || after.count != paths.count) return NO;
    for (NSString *path in paths) {
        if (![before[path] isKindOfClass:NSDictionary.class] ||
            ![(WXStoreDigest(disk[path][@"data"]) ?: [NSData data]) isEqual:after[path]]) return NO;
    }
    NSData *ledgerData = before[dbPath][@"data"], *mapData = before[mapPath][@"data"];
    NSDictionary *ledger = ledgerData ? [NSPropertyListSerialization propertyListWithData:ledgerData
        options:NSPropertyListMutableContainers format:NULL error:nil] : nil;
    NSDictionary *map = mapData ? [NSPropertyListSerialization propertyListWithData:mapData
        options:NSPropertyListMutableContainers format:NULL error:nil] : @{};
    if (![ledger isKindOfClass:NSDictionary.class] || ![map isKindOfClass:NSDictionary.class]) return NO;

    // 已有后续本地操作时保留整笔合并并提示核对，避免将新数据回退到旧快照。
    [pending removeObjectForKey:operation];
    NSData *queueData = WXStorePlist(pending);
    if (!queueData) return NO;
    NSMutableDictionary *writes = [before mutableCopy];
    writes[syncPath] = @{@"data":queueData};
    BOOL saved = [self commitFiles_unlocked:writes.allKeys preferences:@[] apply:^BOOL{
        return [self applyFileSnapshot:@{@"files":writes, @"prefs":@{}}];
    } error:nil];
    if (saved) {
        [_db setDictionary:ledger];
        self.mergedMap = [map mutableCopy];
        [self ledgerChanged_unlocked];
        [self publishLedgerChange_unlocked];
    }
    return saved;
}

- (NSDictionary<NSString *, NSString *> *)mergedCustomerAliases {
    [_lock lock];
    NSMutableDictionary *aliases = [NSMutableDictionary dictionary];
    for (NSString *source in [self mergedMap_unlocked]) {
        NSString *target = [self resolvedWxidForWxid:source];
        if (![target isEqualToString:source]) aliases[source] = target;
    }
    [_lock unlock];
    return aliases;
}

- (NSString *)resolvedWxidForWxid:(NSString *)wxid {
    if (wxid.length == 0) return wxid;
    [_lock lock];
    NSDictionary *map = [self mergedMap_unlocked];
    NSString *cur = wxid;
    NSMutableSet *seen = [NSMutableSet set];
    // 最多跳 8 层，防止环导致死循环
    for (NSInteger i = 0; i < 8 && !_db[cur]; i++) {
        NSString *next = map[cur];
        if (next.length == 0 || [next isEqualToString:cur] || [seen containsObject:next]) break;
        [seen addObject:next];
        cur = next;
    }
    BOOL found = _db[cur] != nil;
    [_lock unlock];
    return found ? cur : wxid;
}

- (BOOL)deleteWxid:(NSString *)wxid {
    if (wxid.length == 0) return NO;
    [_lock lock];
    NSDictionary *orders = [WXOrderStore readStateAtPath:[self orderStatePath] error:nil];
    if (!orders) { [_lock unlock]; return NO; }
    for (NSDictionary *order in [orders[@"orders"] allValues]) {
        if ([order[@"wxid"] isEqual:wxid]) { [_lock unlock]; return NO; }
    }
    NSDictionary *pending = [self pendingTransactionSyncOperations];
    if (!pending) { [_lock unlock]; return NO; }
    for (NSDictionary *operation in pending.allValues) {
        if ([operation[@"wxid"] isEqual:wxid] || [operation[@"source_wxid"] isEqual:wxid] ||
            [operation[@"target_wxid"] isEqual:wxid]) { [_lock unlock]; return NO; }
    }
    if (!_db[wxid] || ![self backup_unlocked]) { [_lock unlock]; return NO; }
    NSMutableDictionary *database = [_db mutableCopy];
    [database removeObjectForKey:wxid];

    // 清掉映射里与被删客户有关的关系，避免查询跳到已不存在的档案
    NSMutableDictionary *map = [[self mergedMap_unlocked] mutableCopy];
    NSArray *keys = [map allKeys];
    for (NSString *k in keys) {
        if ([map[k] isEqualToString:wxid]) [map removeObjectForKey:k];
    }
    [map removeObjectForKey:wxid];
    if (![self replaceDatabase_unlocked:database aliases:map]) { [_lock unlock]; return NO; }
    [self appendOpLog_unlocked:@"删除客户" detail:wxid];
    [_lock unlock];
    [self clearPendingClaimCodeForWxid:wxid];
    [[WXSyncService sharedService] purgeOutboxForWxid:wxid];
    return YES;
}

- (NSArray<NSString *> *)allWxidsSortedByPoints {
    [_lock lock];
    NSArray *keys = [self sortedKeys_unlocked];
    [_lock unlock];
    return keys;
}

- (NSInteger)pointsForWxid:(NSString *)wxid {
    if (wxid.length == 0) return 0;
    [_lock lock];
    wxid = [self resolvedWxidForWxid:wxid];
    NSInteger p = [_db[wxid][@"points"] integerValue];
    [_lock unlock];
    return p;
}

- (NSInteger)metersForWxid:(NSString *)wxid {
    if (wxid.length == 0) return 0;
    [_lock lock];
    wxid = [self resolvedWxidForWxid:wxid];
    NSInteger m = [_db[wxid][@"meters"] integerValue];
    [_lock unlock];
    return m;
}

- (void)addMeters:(NSInteger)meters forWxid:(NSString *)wxid note:(NSString *)note {
    if (wxid.length == 0 || meters == 0) return;
    NSString *kind = meters > 0 ? WXMemberPurchaseKind : WXMemberReturnKind;
    [self addDelta:0 meters:meters forWxid:wxid note:note raw:note ?: @"" kind:kind error:nil];
}

- (NSUInteger)totalCount {
    [_lock lock];
    NSUInteger n = _db.count;
    [_lock unlock];
    return n;
}

- (NSUInteger)rankForWxid:(NSString *)wxid {
    [_lock lock];
    wxid = [self resolvedWxidForWxid:wxid];
    NSInteger mine = [_db[wxid][@"points"] integerValue];
    NSUInteger rank = 1;
    for (NSString *k in _db) {
        NSInteger p = [_db[k][@"points"] integerValue];
        if (p > mine) rank++;
    }
    [_lock unlock];
    return rank;
}

- (NSDictionary *)latestStandalonePurchase:(NSString *)wxid {
    [_lock lock];
    NSDictionary *latest = nil;
    for (NSDictionary *r in _db[[self resolvedWxidForWxid:wxid]][@"records"]) {
        if (r[@"order_id"] || [r[@"reversed"] boolValue] || [r[@"meters"] integerValue] <= 0 ||
            !( !r[@"kind"] || [r[@"kind"] isEqual:WXMemberPurchaseKind] || [r[@"kind"] isEqual:@"order"])) continue;
        if (!latest || [r[@"stamp"] doubleValue] > [latest[@"stamp"] doubleValue]) latest = r;
    }
    NSDictionary *result = [latest copy];
    [_lock unlock];
    return result;
}

- (NSArray<WXPointsRecord *> *)recordsForWxid:(NSString *)wxid limit:(NSUInteger)limit {
    if (wxid.length == 0) return @[];
    [_lock lock];
    wxid = [self resolvedWxidForWxid:wxid];
    NSArray *arr = _db[wxid][@"records"] ?: @[];
    NSUInteger n = MIN(limit, arr.count);
    NSMutableArray *out = [NSMutableArray array];
    for (NSUInteger i = 0; i < n; i++) {
        NSDictionary *d = arr[i];
        WXPointsRecord *r = [WXPointsRecord new];
        r.date  = d[@"date"]  ?: @"";
        r.stamp = [d[@"stamp"] doubleValue];
        r.note  = d[@"note"]  ?: @"";
        r.raw   = d[@"raw"]   ?: @"";
        r.delta = [d[@"delta"] integerValue];
        r.meters = [d[@"meters"] integerValue];
        r.recordID = d[@"id"];
        r.reversed = [d[@"reversed"] boolValue];
        r.fromCloud = [d[@"fromCloud"] boolValue];
        r.cloudRep = [d[@"cloudRep"] isKindOfClass:[NSString class]] ? d[@"cloudRep"] : nil;
        r.referralCount = [d[@"referralCount"] unsignedIntegerValue];
        r.referralRate = [d[@"referralRate"] unsignedIntegerValue];
        r.kind = d[@"kind"] ?: (r.meters > 0 ? WXMemberPurchaseKind : (r.meters < 0 ? WXMemberReturnKind :
            (r.delta < 0 ? WXMemberDebitKind : WXMemberCreditKind)));
        [out addObject:r];
    }
    [_lock unlock];
    return out;
}

- (NSDate *)latestEffectivePurchaseDateForWxid:(NSString *)wxid {
    if (wxid.length == 0) return nil;
    [_lock lock];
    wxid = [self resolvedWxidForWxid:wxid];
    NSDictionary *bucket = _db[wxid];
    double maxStamp = [bucket[@"archivedLastPurchaseStamp"] doubleValue];
    NSArray *arr = bucket[@"records"] ?: @[];
    for (NSDictionary *d in arr) {
        if (![d isKindOfClass:[NSDictionary class]]) continue;
        if ([d[@"reversed"] boolValue]) continue;
        NSInteger meters = [d[@"meters"] integerValue];
        if (meters <= 0) continue;
        NSString *kind = [d[@"kind"] isKindOfClass:[NSString class]] ? d[@"kind"] : WXMemberPurchaseKind;
        if (![kind isEqualToString:WXMemberPurchaseKind] && ![kind isEqualToString:@"order"]) continue;
        if ([d[@"raw"] isEqual:@"sales_order"]) continue;
        double s = [d[@"stamp"] doubleValue];
        if (s > maxStamp) maxStamp = s;
    }
    [_lock unlock];
    return maxStamp > 0 ? [NSDate dateWithTimeIntervalSince1970:maxStamp] : nil;
}

- (NSString *)summaryForWxid:(NSString *)wxid {
    [self flush];
    wxid = [self resolvedWxidForWxid:wxid];
    NSInteger pts = [self pointsForWxid:wxid];
    NSDictionary *lv = [[WXSettings shared] levelForMeters:[self metersForWxid:wxid]];
    NSUInteger referralCount = [self referralCountForWxid:wxid];
    NSString *referralLine = referralCount > 0
        ? [NSString stringWithFormat:@"\n推荐伙伴：%lu 人（推荐奖励共 %ld 积分）",
           (unsigned long)referralCount, (long)[self referralPointsForWxid:wxid]]
        : @"";
    NSMutableString *s = [NSMutableString stringWithFormat:
                          @"【%@】\n当前积分：%ld\n累计净采购：%ld 米\n当前等级：%@\n等级福利：%@\n礼品兑换：%lu 次%@\n排名：第 %lu 名 / 共 %lu 人\n\n最近流水：\n",
                          [self aliasForWxid:wxid],
                          (long)pts,
                          (long)[self metersForWxid:wxid],
                          lv[@"name"] ?: @"—",
                          lv[@"benefit"] ?: @"—",
                          (unsigned long)[self redemptionCountForWxid:wxid],
                          referralLine,
                          (unsigned long)[self rankForWxid:wxid],
                          (unsigned long)[self totalCount]];
    NSArray *recs = [self recordsForWxid:wxid limit:8];
    if (recs.count == 0) {
        [s appendString:@"（暂无记录）"];
    } else {
        for (WXPointsRecord *r in recs) {
            if (r.referralCount > 0) {
                [s appendFormat:@"%@  推荐 %lu 人 × %lu 分/人 · +%ld 积分\n",
                 r.date, (unsigned long)r.referralCount, (unsigned long)r.referralRate, (long)r.delta];
            } else if (r.meters != 0) {
                [s appendFormat:@"%@  %ld米  %@\n",
                 r.date, (long)r.meters, r.note];
            } else {
                [s appendFormat:@"%@  %@%ld  %@\n",
                 r.date, r.delta >= 0 ? @"+" : @"", (long)r.delta, r.note];
            }
        }
    }
    return s;
}

- (NSString *)customerQueryReplyForWxid:(NSString *)wxid {
    return [self customerQueryReplyForWxid:wxid contactWxid:wxid];
}

- (NSString *)customerQueryReplyForWxid:(NSString *)wxid contactWxid:(NSString *)contactWxid {
    [_lock lock];
    NSDictionary *bucket = [_db[[self resolvedWxidForWxid:wxid] ?: @""] copy];
    [_lock unlock];
    NSInteger balance = [bucket[@"points"] integerValue];
    WXSettings *settings = [WXSettings shared];
    NSString *tier = [settings levelForMeters:[bucket[@"meters"] integerValue]][@"name"] ?: @"普通会员";
    NSString *salutation = [WXContactHelper salutationForWxid:contactWxid options:settings.salutationOptions
        fallback:settings.salutationFallback];
    NSInteger meters = [bucket[@"meters"] integerValue];
    NSMutableString *reply = [NSMutableString stringWithFormat:@"%@，您当前有 %ld 积分（累计 %ld 米 ·【%@】），积分可在会员商城免费换好礼~",
                              salutation, (long)balance, (long)meters, tier];
    NSUInteger referralCount = [bucket[@"referralCount"] unsignedIntegerValue];
    if (referralCount > 0) {
        [reply appendFormat:@"您已推荐 %lu 位伙伴，获得 %ld 积分。",
         (unsigned long)referralCount, (long)[self referralPointsForWxid:wxid]];
    }
    return reply;
}

- (NSString *)summaryAll {
    [self flush];
    NSMutableString *s = [NSMutableString stringWithString:@"【全部客户积分】\n"];
    [_lock lock];
    NSArray *keys = [self sortedKeys_unlocked];
    NSMutableArray<NSDictionary *> *snapshot = [NSMutableArray arrayWithCapacity:keys.count];
    for (NSString *k in keys) {
        [snapshot addObject:@{ @"wxid": k ?: @"", @"points": _db[k][@"points"] ?: @0 }];
    }
    [_lock unlock];
    for (NSDictionary *item in snapshot) {
        [s appendFormat:@"%@ : %ld\n", [self aliasForWxid:item[@"wxid"]], (long)[item[@"points"] integerValue]];
    }
    [s appendFormat:@"\n共 %lu 位客户。文件：%@", (unsigned long)snapshot.count, [self plistPath]];
    return s;
}

#pragma mark - 内部（调用时已持锁）

// The undo file is the commit marker. It contains only plugin-owned destinations.
- (NSString *)fileTransactionPath {
    return [[self dataDirectory] stringByAppendingPathComponent:@"wxpoints_transaction_undo.plist"];
}

- (NSString *)restoreStagingPath {
    return [[self dataDirectory] stringByAppendingPathComponent:@"wxpoints_restore_staged.plist"];
}

- (BOOL)applyFileSnapshot:(NSDictionary *)snapshot {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSDictionary *files = snapshot[@"files"];
    NSSet *allowed = [NSSet setWithArray:@[[self plistPath], [self mergedMapPath], [self pendingClaimPath],
        [self cloudSeenPath], [self cloudCheckpointPath], [self transactionSyncPath], [WXSettings defaultSettingsPath],
        [WXFreightStore.shared storeFilePath], [WXRepCommon followupPath], [self orderStatePath]]];
    NSDictionary *prefs = snapshot[@"prefs"];
    if (![files isKindOfClass:NSDictionary.class] || (prefs && ![prefs isKindOfClass:NSDictionary.class])) return NO;
    for (NSString *key in prefs) {
        if (![WXBackupPreferenceKeys() containsObject:key] || ![prefs[key] isKindOfClass:NSDictionary.class]) return NO;
    }
    for (NSString *path in files) {
        NSDictionary *entry = files[path];
        if (![allowed containsObject:path] || ![entry isKindOfClass:NSDictionary.class]) return NO;
        if (entry[@"data"] && ![entry[@"data"] isKindOfClass:NSData.class]) return NO;
    }
    for (NSString *path in files) {
        NSDictionary *entry = files[path];
        NSData *data = entry[@"data"];
        if (data) {
            if (![fm createDirectoryAtPath:path.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil] ||
                ![data writeToFile:path options:NSDataWritingAtomic error:nil]) return NO;
        } else {
            NSError *removeError = nil;
            if (![fm removeItemAtPath:path error:&removeError] &&
                !([removeError.domain isEqualToString:NSCocoaErrorDomain] && removeError.code == NSFileNoSuchFileError)) return NO;
        }
    }
    if (prefs.count) {
        NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
        for (NSString *key in prefs) {
            id value = prefs[key][@"value"];
            if (value) [defaults setObject:value forKey:key];
            else [defaults removeObjectForKey:key];
        }
        if (![defaults synchronize]) return NO;
    }
    return YES;
}

- (BOOL)recoverFileTransaction_unlocked {
    NSString *path = [self fileTransactionPath];
    NSError *readError = nil;
    NSData *data = [NSData dataWithContentsOfFile:path options:0 error:&readError];
    if (!data) return [readError.domain isEqualToString:NSCocoaErrorDomain] && readError.code == NSFileReadNoSuchFileError;
    NSDictionary *snapshot = [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:nil];
    return [snapshot isKindOfClass:NSDictionary.class] && [self applyFileSnapshot:snapshot] &&
        [NSFileManager.defaultManager removeItemAtPath:path error:nil];
}

- (BOOL)commitFiles_unlocked:(NSArray<NSString *> *)paths preferences:(NSArray<NSString *> *)keys
                      apply:(BOOL (^)(void))apply error:(NSError **)error {
    NSString *journal = [self fileTransactionPath];
    NSFileManager *fm = NSFileManager.defaultManager;
    if ([fm fileExistsAtPath:journal]) {
        if (error) *error = WXStoreError(@"上一次写入尚待恢复，请检查设备存储后重启微信。");
        return NO;
    }
    NSMutableDictionary *files = [NSMutableDictionary dictionary];
    for (NSString *path in paths) {
        NSError *readError = nil;
        NSData *data = [NSData dataWithContentsOfFile:path options:0 error:&readError];
        if (!data && !([readError.domain isEqualToString:NSCocoaErrorDomain] && readError.code == NSFileReadNoSuchFileError)) {
            if (error) *error = WXStoreError(@"无法读取当前数据的快照，未执行写入。");
            return NO;
        }
        files[path] = data ? @{@"data":data} : @{};
    }
    NSMutableDictionary *prefs = [NSMutableDictionary dictionary];
    for (NSString *key in keys) {
        id value = [NSUserDefaults.standardUserDefaults objectForKey:key];
        prefs[key] = value ? @{@"value":value} : @{};
    }
    NSData *undo = WXStorePlist(@{@"files":files, @"prefs":prefs});
    if (![undo writeToFile:journal options:NSDataWritingAtomic | NSDataWritingFileProtectionCompleteUntilFirstUserAuthentication error:error]) {
        if (error && !*error) *error = WXStoreError(@"无法保存回滚快照，未执行写入。");
        return NO;
    }
    if (apply() && [fm removeItemAtPath:journal error:nil]) return YES;
    BOOL recovered = [self recoverFileTransaction_unlocked];
    if (!recovered) atomic_store(&WXRecoveryBlocked, YES);
    if (error && (!recovered || !*error)) *error = WXStoreError(recovered ? @"写入失败，已恢复操作前的数据。" : @"写入中断，回滚快照已保留。请先恢复设备存储，再重启微信。");
    return NO;
}

- (BOOL)flush_unlocked {
    return [self writeDatabase_unlockedWithNotification:YES];
}

/// Serializes the latest database while locked. Observers receive only committed writes.
- (BOOL)writeDatabase_unlockedWithNotification:(BOOL)notify {
    if (WXMemberRecoveryBlocked() || [NSFileManager.defaultManager fileExistsAtPath:[self fileTransactionPath]]) return NO;
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:_db
                                                              format:NSPropertyListXMLFormat_v1_0
                                                             options:0
                                                               error:nil];
    NSString *path = [self plistPath];
    BOOL saved = data && [data writeToFile:path atomically:YES];
    self.dirty = !saved;
    if (saved) [self ledgerChanged_unlocked];
    if (!saved || !notify) return saved;

    [self publishLedgerChange_unlocked];
    return YES;
}

- (void)publishLedgerChange_unlocked {
    [WXPluginBridge noteDataBroadcast];
    NSDictionary *info = @{ @"path": [self plistPath],
                            @"time": [self nowString],
                            @"customerCount": @(_db.count),
                            @"schema": @"wxpoints.datafile.v1" };
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter]
         postNotificationName:WeChatPointsDataFileDidUpdateNotification object:nil userInfo:info];
    });
}

static NSString *WXEscapeCSVField(NSString *x) {
    NSString *s = [x isKindOfClass:[NSString class]] ? x : @"";
    if (s.length > 0) {
        unichar c0 = [s characterAtIndex:0];
        if (c0 == '=' || c0 == '+' || c0 == '-' || c0 == '@' || c0 == '\t' || c0 == '\r') {
            s = [@"'" stringByAppendingString:s];
        }
    }
    s = [s stringByReplacingOccurrencesOfString:@"\"" withString:@"\"\""];
    s = [s stringByReplacingOccurrencesOfString:@"\r\n" withString:@" "];
    s = [s stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
    s = [s stringByReplacingOccurrencesOfString:@"\r" withString:@" "];
    return s;
}

/// M-2：截断前把溢出记录归档到 backups/archive/records_YYYY-MM.csv（调用时已持锁）。
/// 字段与导出 CSV 口径一致（日期、delta、米数、kind、note、raw）；归档失败返回 NO，
/// 调用方保留原记录、不静默丢弃。记录里缺失的字段按空值处理（addMeters 的流水没有 kind/id）。
- (BOOL)archiveOverflowRecords:(NSArray<NSDictionary *> *)overflow forWxid:(NSString *)wxid {
    if (overflow.count == 0) return YES;
    NSString *dir = [[self backupDirectory] stringByAppendingPathComponent:@"archive"];
    NSError *dirError = nil;
    if (![[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES
                                                     attributes:nil error:&dirError]) {
        NSLog(@"[WeChatPoints] archive dir failed: %@", dirError);
        return NO;
    }
    NSString *month = [WXStoreDateFormatter(@"yyyy-MM") stringFromDate:[NSDate date]];
    NSString *path = [dir stringByAppendingPathComponent:
                      [NSString stringWithFormat:@"records_%@.csv", month]];
    BOOL needHeader = ![[NSFileManager defaultManager] fileExistsAtPath:path];
    NSMutableString *csv = [NSMutableString string];
    if (needHeader) [csv appendString:@"\uFEFF时间,客户wxid,增减,米数,种类,说明,原指令\n"];
    for (NSDictionary *r in overflow) {
        [csv appendFormat:@"%@,%@,%ld,%ld,\"%@\",\"%@\",\"%@\"\n",
         WXEscapeCSVField(r[@"date"]), WXEscapeCSVField(wxid),
         (long)[r[@"delta"] integerValue], (long)[r[@"meters"] integerValue],
         WXEscapeCSVField(r[@"kind"]), WXEscapeCSVField(r[@"note"]), WXEscapeCSVField(r[@"raw"])];
    }
    NSData *data = [csv dataUsingEncoding:NSUTF8StringEncoding];
    NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:path];
    if (fh) {
        @try {
            [fh seekToEndOfFile];
            [fh writeData:data];
        } @catch (NSException *e) {
            NSLog(@"[WeChatPoints] archive append failed: %@", e.reason);
            [fh closeFile];
            return NO;
        }
        [fh closeFile];
        return YES;
    }
    BOOL ok = [data writeToFile:path atomically:YES];
    if (!ok) NSLog(@"[WeChatPoints] archive write failed: %@", path);
    return ok;
}

- (BOOL)appendCSV_unlockedDate:(NSString *)date
                          wxid:(NSString *)wxid
                         alias:(NSString *)alias
                         delta:(NSInteger)delta
                        meters:(NSInteger)meters
                          note:(NSString *)note
                           raw:(NSString *)raw {
    NSString *path = [self csvPath];
    BOOL needHeader = ![[NSFileManager defaultManager] fileExistsAtPath:path];
    NSMutableString *line = [NSMutableString string];
    if (needHeader) [line appendString:@"\uFEFF时间,客户wxid,备注,增减,米数,说明,原指令\n"];
    [line appendFormat:@"%@,%@,\"%@\",%ld,%ld,\"%@\",\"%@\"\n",
     WXEscapeCSVField(date), WXEscapeCSVField(wxid), WXEscapeCSVField(alias),
     (long)delta, (long)meters, WXEscapeCSVField(note), WXEscapeCSVField(raw)];
    NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:path];
    if (fh) {
        @try {
            [fh seekToEndOfFile];
            [fh writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
        } @catch (NSException *e) {
            NSLog(@"[WeChatPoints] append CSV failed: %@", e.reason);
            [fh closeFile];
            return NO;
        }
        [fh closeFile];
        return YES;
    }
    return [[line dataUsingEncoding:NSUTF8StringEncoding] writeToFile:path atomically:YES];
}

#pragma mark - 统计

- (NSDictionary *)statistics {
    return [self statisticsIncludingLevels:YES];
}

- (NSDictionary *)ledgerTotals {
    return [self statisticsIncludingLevels:NO];
}

- (NSDictionary *)statisticsIncludingLevels:(BOOL)includeLevels {
    [_lock lock];
    NSUInteger customers = _db.count;
    NSInteger totalPoints = 0, totalMeters = 0;
    NSMutableDictionary *levelCount = [NSMutableDictionary dictionary];
    WXSettings *cfg = includeLevels ? [WXSettings shared] : nil;
    for (NSString *k in _db) {
        NSInteger p = [_db[k][@"points"] integerValue];
        totalPoints += p;
        totalMeters += [_db[k][@"meters"] integerValue];
        if (includeLevels) {
            NSString *lvName = [cfg levelForMeters:[_db[k][@"meters"] integerValue]][@"name"] ?: @"未分级";
            levelCount[lvName] = @([levelCount[lvName] integerValue] + 1);
        }
    }
    [_lock unlock];
    return @{ @"customers":@(customers),
              @"totalPoints":@(totalPoints),
              @"totalMeters":@(totalMeters),
              @"levels":levelCount };
}

- (NSDictionary<NSString *, NSNumber *> *)ledgerSummaryForMonth:(NSDate *)date {
    NSCalendar *calendar = WXStoreDateFormatter(@"yyyy-MM-dd").calendar;
    calendar.timeZone = [NSTimeZone timeZoneWithName:@"Asia/Shanghai"];
    NSDate *day = [calendar startOfDayForDate:date];
    NSDate *month = nil;
    [calendar rangeOfUnit:NSCalendarUnitMonth startDate:&month interval:NULL forDate:day];
    NSDate *nextMonth = [calendar dateByAddingUnit:NSCalendarUnitMonth value:1 toDate:month options:0];
    return [self ledgerSummaryFrom:month to:nextMonth includingDay:day];
}

- (NSDictionary<NSString *, NSDictionary *> *)performanceReviewForPeriod:(NSString *)period date:(NSDate *)date {
    NSDateFormatter *format = WXStoreDateFormatter(@"yyyy-MM-dd");
    NSCalendar *calendar = format.calendar;
    calendar.timeZone = format.timeZone;
    calendar.firstWeekday = 2;
    NSCalendarUnit unit = [period isEqualToString:@"week"] ? NSCalendarUnitWeekOfYear : NSCalendarUnitMonth;
    NSDate *start = nil;
    [calendar rangeOfUnit:unit startDate:&start interval:NULL forDate:date];
    NSDate *today = [calendar startOfDayForDate:date];
    NSDate *tomorrow = [calendar dateByAddingUnit:NSCalendarUnitDay value:1 toDate:today options:0];
    NSDate *previous = [calendar dateByAddingUnit:unit value:-1 toDate:start options:0];
    NSDate *earlier = [calendar dateByAddingUnit:unit value:-1 toDate:previous options:0];
    return @{@"current": [self ledgerSummaryFrom:start to:tomorrow includingDay:today],
             @"previous": [self ledgerSummaryFrom:previous to:start includingDay:today],
             @"earlier": [self ledgerSummaryFrom:earlier to:previous includingDay:today]};
}

- (NSDictionary<NSString *, NSNumber *> *)ledgerSummaryFrom:(NSDate *)start to:(NSDate *)end includingDay:(NSDate *)day {
    NSDateFormatter *format = WXStoreDateFormatter(@"yyyy-MM-dd");
    NSCalendar *calendar = format.calendar;
    calendar.timeZone = format.timeZone;
    NSDate *nextDay = [calendar dateByAddingUnit:NSCalendarUnitDay value:1 toDate:day options:0];
    NSTimeInterval dayStart = day.timeIntervalSince1970, dayEnd = nextDay.timeIntervalSince1970;
    NSTimeInterval monthStart = start.timeIntervalSince1970, monthEnd = end.timeIntervalSince1970;
    NSString *dayKey = [format stringFromDate:day];
    NSString *monthStartKey = [format stringFromDate:start];
    NSString *monthEndKey = [format stringFromDate:end];

    NSInteger monthlyNetMeters = 0, dailyNetMeters = 0, monthlyNetPoints = 0, purchaseMeters = 0, returnMeters = 0;
    NSUInteger monthlyActiveCustomers = 0;
    [_lock lock];
    for (NSDictionary *bucket in _db.allValues) {
        NSInteger customerNetMeters = 0;
        for (NSDictionary *record in bucket[@"records"]) {
            if (![record isKindOfClass:NSDictionary.class] || [record[@"reversed"] boolValue]) continue;
            BOOL onDay = NO;
            NSNumber *stamp = record[@"stamp"];
            if ([stamp isKindOfClass:NSNumber.class] && stamp.doubleValue > 0) {
                NSTimeInterval timestamp = stamp.doubleValue;
                if (timestamp < monthStart || timestamp >= monthEnd) continue;
                onDay = timestamp >= dayStart && timestamp < dayEnd;
            } else {
                NSString *legacyDate = record[@"date"];
                if (![legacyDate isKindOfClass:NSString.class] || legacyDate.length < 10) continue;
                NSString *key = [legacyDate substringToIndex:10];
                if ([key compare:monthStartKey] == NSOrderedAscending ||
                    [key compare:monthEndKey] != NSOrderedAscending) continue;
                onDay = [key isEqualToString:dayKey];
            }
            NSInteger meters = [record[@"meters"] integerValue];
            monthlyNetMeters += meters;
            monthlyNetPoints += [record[@"delta"] integerValue];
            customerNetMeters += meters;
            if (onDay) dailyNetMeters += meters;
            if (meters > 0) {
                purchaseMeters += meters;
            } else if (meters < 0) {
                returnMeters -= meters;
            }
        }
        // 全插件统一口径：当月净采购（采购减退货）> 0 才计为「本月开单 / 当月已开单」
        if (customerNetMeters > 0) monthlyActiveCustomers++;
    }
    [_lock unlock];
    NSString *archive = [[self backupDirectory] stringByAppendingPathComponent:@"archive"];
    BOOL archived = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:archive error:NULL].count > 0;
    return @{@"monthlyNetMeters": @(monthlyNetMeters), @"dailyNetMeters": @(dailyNetMeters),
             @"monthlyActiveCustomers": @(monthlyActiveCustomers), @"monthlyNetPoints": @(monthlyNetPoints),
             @"purchaseMeters": @(purchaseMeters), @"returnMeters": @(returnMeters), @"hasArchivedRecords": @(archived)};
}

- (NSDictionary<NSString *, NSDictionary<NSString *, NSNumber *> *> *)monthlyMeterBreakdownForDate:(NSDate *)date {
    NSDateFormatter *format = WXStoreDateFormatter(@"yyyy-MM-dd");
    NSCalendar *calendar = format.calendar;
    calendar.timeZone = format.timeZone;
    NSDate *target = date ?: [NSDate date];
    NSDate *monthStartDate = nil;
    if (![calendar rangeOfUnit:NSCalendarUnitMonth startDate:&monthStartDate interval:NULL forDate:target]) {
        return @{};
    }
    NSDate *monthEndDate = [calendar dateByAddingUnit:NSCalendarUnitMonth value:1 toDate:monthStartDate options:0];
    NSTimeInterval monthStart = monthStartDate.timeIntervalSince1970;
    NSTimeInterval monthEnd = monthEndDate.timeIntervalSince1970;
    NSString *monthStartKey = [format stringFromDate:monthStartDate];
    NSString *monthEndKey = [format stringFromDate:monthEndDate];

    NSMutableDictionary<NSString *, NSDictionary<NSString *, NSNumber *> *> *result = [NSMutableDictionary dictionary];
    [_lock lock];
    for (NSString *wxid in _db) {
        NSDictionary *bucket = _db[wxid];
        NSInteger purchase = 0, returned = 0;
        for (NSDictionary *record in bucket[@"records"]) {
            if (![record isKindOfClass:NSDictionary.class] || [record[@"reversed"] boolValue]) continue;
            NSNumber *stamp = record[@"stamp"];
            if ([stamp isKindOfClass:NSNumber.class] && stamp.doubleValue > 0) {
                NSTimeInterval ts = stamp.doubleValue;
                if (ts < monthStart || ts >= monthEnd) continue;
            } else {
                NSString *legacyDate = record[@"date"];
                if (![legacyDate isKindOfClass:NSString.class] || legacyDate.length < 10) continue;
                NSString *key = [legacyDate substringToIndex:10];
                if ([key compare:monthStartKey] == NSOrderedAscending ||
                    [key compare:monthEndKey] != NSOrderedAscending) continue;
            }
            NSInteger meters = [record[@"meters"] integerValue];
            if (meters > 0) purchase += meters;
            else if (meters < 0) returned -= meters;
        }
        result[wxid] = @{
            @"purchase": @(purchase),
            @"return": @(returned),
            @"net": @(purchase - returned)
        };
    }
    [_lock unlock];
    return [result copy];
}


#pragma mark - 导出

static NSString *WXWeeklyMaskedName(NSString *name) {
    if (![name isKindOfClass:[NSString class]]) return @"会员**";
    NSString *clean = [[name stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] precomposedStringWithCanonicalMapping];
    if (!clean.length) return @"会员**";
    NSRange first = [clean rangeOfComposedCharacterSequenceAtIndex:0];
    NSString *initial = [clean substringWithRange:first];
    if ([initial rangeOfString:@"^\\p{L}\\p{M}*$" options:NSRegularExpressionSearch].location == NSNotFound)
        return @"会员**";
    __block NSUInteger characters = 0;
    [clean enumerateSubstringsInRange:NSMakeRange(0, clean.length)
                              options:NSStringEnumerationByComposedCharacterSequences
                           usingBlock:^(NSString *part, NSRange range, NSRange enclosingRange, BOOL *stop) {
        if (++characters == 6) *stop = YES;
    }];
    return [initial stringByPaddingToLength:initial.length + MAX((NSUInteger)1, characters - 1)
                                 withString:@"*" startingAtIndex:0];
}

- (NSDictionary *)rankingForPeriod:(NSString *)period date:(NSDate *)date error:(NSError **)error {
    NSString *p = ([period isEqualToString:@"month"] || [period isEqualToString:@"year"]) ? period : @"week";
    NSCalendar *calendar = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
    calendar.timeZone = [NSTimeZone timeZoneWithName:@"Asia/Shanghai"];
    calendar.firstWeekday = 2;
    NSDate *target = date ?: [NSDate date];
    NSDate *start = nil;
    NSDate *end = nil;
    NSDateFormatter *format = [NSDateFormatter new];
    format.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    format.calendar = calendar;
    format.timeZone = calendar.timeZone;
    format.dateFormat = @"yyyy-MM-dd";

    NSString *periodKey = @"";
    if ([p isEqualToString:@"month"]) {
        if (![calendar rangeOfUnit:NSCalendarUnitMonth startDate:&start interval:NULL forDate:target]) {
            if (error) *error = [NSError errorWithDomain:@"WXPointsWeeklyRanking" code:2
                                               userInfo:@{NSLocalizedDescriptionKey: @"无法计算月份，请重新选择日期。"}];
            return nil;
        }
        end = [calendar dateByAddingUnit:NSCalendarUnitMonth value:1 toDate:start options:0];
        NSDateFormatter *mf = [NSDateFormatter new];
        mf.locale = format.locale; mf.calendar = calendar; mf.timeZone = calendar.timeZone;
        mf.dateFormat = @"yyyy-MM";
        periodKey = [mf stringFromDate:start] ?: @"";
    } else if ([p isEqualToString:@"year"]) {
        if (![calendar rangeOfUnit:NSCalendarUnitYear startDate:&start interval:NULL forDate:target]) {
            if (error) *error = [NSError errorWithDomain:@"WXPointsWeeklyRanking" code:2
                                               userInfo:@{NSLocalizedDescriptionKey: @"无法计算年份，请重新选择日期。"}];
            return nil;
        }
        end = [calendar dateByAddingUnit:NSCalendarUnitYear value:1 toDate:start options:0];
        NSDateFormatter *yf = [NSDateFormatter new];
        yf.locale = format.locale; yf.calendar = calendar; yf.timeZone = calendar.timeZone;
        yf.dateFormat = @"yyyy";
        periodKey = [yf stringFromDate:start] ?: @"";
    } else {
        if (![calendar rangeOfUnit:NSCalendarUnitWeekOfYear startDate:&start interval:NULL forDate:target]) {
            if (error) *error = [NSError errorWithDomain:@"WXPointsWeeklyRanking" code:2
                                               userInfo:@{NSLocalizedDescriptionKey: @"无法计算周次，请重新选择日期。"}];
            return nil;
        }
        end = [calendar dateByAddingUnit:NSCalendarUnitDay value:7 toDate:start options:0];
        periodKey = [format stringFromDate:start] ?: @"";
    }
    NSString *startDay = [format stringFromDate:start];
    NSString *endDay = [format stringFromDate:end];

    [_lock lock];
    NSMutableDictionary *snapshot = [NSMutableDictionary dictionaryWithCapacity:_db.count];
    [_db enumerateKeysAndObjectsUsingBlock:^(NSString *wxid, NSDictionary *bucket, BOOL *stop) {
        snapshot[wxid] = [bucket copy];
    }];
    [_lock unlock];

    NSMutableArray<NSDictionary *> *ranked = [NSMutableArray array];
    for (NSString *wxid in snapshot) {
        NSDictionary *bucket = snapshot[wxid];
        NSInteger net = 0;
        for (NSDictionary *record in bucket[@"records"]) {
            if (![record isKindOfClass:[NSDictionary class]]) continue;
            if ([record[@"reversed"] boolValue]) continue;
            if ([record[@"stamp"] isKindOfClass:[NSNumber class]]) {
                NSDate *event = [NSDate dateWithTimeIntervalSince1970:[record[@"stamp"] doubleValue]];
                if ([event compare:start] == NSOrderedAscending || [event compare:end] != NSOrderedAscending) continue;
            } else {
                NSString *stamp = record[@"date"];
                if (![stamp isKindOfClass:[NSString class]] || stamp.length < 10) continue;
                NSString *day = [stamp substringToIndex:10];
                if ([day compare:startDay] == NSOrderedAscending || [day compare:endDay] != NSOrderedAscending)
                    continue;
            }
            id meters = record[@"meters"];
            if ([meters respondsToSelector:@selector(integerValue)]) net += [meters integerValue];
        }
        if (net > 0) {
            NSString *province = [self provinceForWxid:wxid];
            [ranked addObject:@{@"id": wxid, @"meters": @(net), @"alias": bucket[@"alias"] ?: @"", @"province":province ?: @""}];
        }
    }
    [ranked sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        NSComparisonResult byMeters = [b[@"meters"] compare:a[@"meters"]];
        return byMeters == NSOrderedSame ? [a[@"id"] compare:b[@"id"]] : byMeters;
    }];

    NSUInteger cap = [p isEqualToString:@"week"] ? 10 : 20;
    NSMutableArray *rows = [NSMutableArray array];
    for (NSUInteger i = 0; i < MIN(cap, ranked.count); i++) {
        NSDictionary *row = ranked[i];
        id alias = row[@"alias"];
        NSString *name = [alias isKindOfClass:[NSString class]] ? alias : @"";
        if (!name.length && ![row[@"id"] hasPrefix:@"__"]) {
            NSString *wxid = row[@"id"];
            if ([NSThread isMainThread]) {
                name = [WXContactHelper displayNameForWxid:wxid];
            } else {
                __block NSString *displayName;
                dispatch_sync(dispatch_get_main_queue(), ^{
                    displayName = [WXContactHelper displayNameForWxid:wxid];
                });
                name = displayName;
            }
        }
        NSString *wxid = row[@"id"] ?: @"";
        NSString *displayName = name.length ? name : (wxid.length > 8 ? [wxid substringFromIndex:wxid.length - 8] : wxid);
        [rows addObject:@{ @"wxid": wxid, @"displayName": displayName ?: @"客户", @"name": WXWeeklyMaskedName(name), @"meters":row[@"meters"], @"province":row[@"province"] }];
    }
    return @{ @"period":p, @"periodKey":periodKey, @"monday":startDay ?: @"", @"rows":[rows copy], @"start":start, @"end":end };
}

- (NSDictionary *)weeklyRankingForDate:(NSDate *)date error:(NSError **)error {
    return [self rankingForPeriod:@"week" date:date error:error];
}

- (NSString *)exportWeeklyRankingCSVPathForDate:(NSDate *)date error:(NSError **)error {
    NSDictionary *ranking = [self weeklyRankingForDate:date error:error];
    return ranking ? [self exportRankingCSV:ranking error:error] : nil;
}

- (NSString *)exportWeeklyRankingCSV:(NSDictionary *)ranking error:(NSError **)error {
    return [self exportRankingCSV:ranking error:error];
}

- (NSString *)exportRankingCSV:(NSDictionary *)ranking error:(NSError **)error {
    NSArray *rows = ranking[@"rows"];
    NSString *period = [ranking[@"period"] isKindOfClass:[NSString class]] ? ranking[@"period"] : @"week";
    NSString *periodKey = [ranking[@"periodKey"] isKindOfClass:[NSString class]] ? ranking[@"periodKey"] : ranking[@"monday"];
    if (!rows.count || !periodKey.length) {
        if (error) *error = [NSError errorWithDomain:@"WXPointsWeeklyRanking" code:1
            userInfo:@{NSLocalizedDescriptionKey:@"所选时间段没有可上榜的拿货流水。"}];
        return nil;
    }
    NSString *col0 = [period isEqualToString:@"month"] ? @"月份" : ([period isEqualToString:@"year"] ? @"年份" : @"周一");
    NSString *prefix = [period isEqualToString:@"month"] ? @"商城月榜" : ([period isEqualToString:@"year"] ? @"商城年榜" : @"商城周榜");
    NSMutableString *csv = [NSMutableString stringWithFormat:@"\uFEFF%@,姓名,米数,省份\r\n", col0];
    for (NSDictionary *row in rows) {
        NSString *province = [WXPointsStore shippingProvinceFromAddress:row[@"province"]];
        [csv appendFormat:@"%@,%@,%@,%@\r\n", periodKey, row[@"name"], row[@"meters"], province];
    }
    NSString *folder = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSUUID UUID].UUIDString];
    if (![[NSFileManager defaultManager] createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:error])
        return nil;
    NSString *path = [folder stringByAppendingPathComponent:[NSString stringWithFormat:@"%@-%@.csv", prefix, periodKey]];
    return [csv writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:error] ? path : nil;
}

- (NSArray *)sortedKeys_unlocked {
    return [_db.allKeys sortedArrayUsingComparator:^NSComparisonResult(id a, id b) {
        NSNumber *pb = [_db[b][@"points"] respondsToSelector:@selector(compare:)] ? _db[b][@"points"] : @(0);
        NSNumber *pa = [_db[a][@"points"] respondsToSelector:@selector(compare:)] ? _db[a][@"points"] : @(0);
        return [@([pb integerValue]) compare:@([pa integerValue])];
    }];
}

- (NSString *)exportCSVPath {
    [self flush];
    // 先在锁内摘出快照，避免锁内做 KVC/通讯录读取（耗时）阻塞
    [_lock lock];
    NSArray *keys = [self sortedKeys_unlocked];
    NSMutableArray *snapshot = [NSMutableArray array];
    NSUInteger rank = 1;
    for (NSString *k in keys) {
        NSDictionary *b = _db[k] ?: @{};
        [snapshot addObject:@{
            @"wxid": k ?: @"",
            @"alias": b[@"alias"] ?: @"",
            @"tags": [b[@"tags"] isKindOfClass:[NSArray class]] ? b[@"tags"] : @[],
            @"points": b[@"points"] ?: @(0),
            @"meters": b[@"meters"] ?: @(0),
            @"redemptionCount": b[@"redemptionCount"] ?: @0,
            @"rank": @(rank++),
            @"records": b[@"records"] ?: @[]
        }];
    }
    [_lock unlock];

    WXSettings *settings = [WXSettings shared];
    NSMutableString *csv = [NSMutableString stringWithString:@"\uFEFF客户名称,识别码(wxid),标签,积分,累计米数,排名,会员等级,兑换次数\n"];
    for (NSDictionary *row in snapshot) {
        NSString *wxid = row[@"wxid"] ?: @"";
        // 客户名称：后台备注 > 微信通讯录显示名 > wxid 后8位
        NSString *name = WXEscapeCSVField([self aliasForWxid:wxid]);
        NSString *wxidEscaped = WXEscapeCSVField(wxid);
        NSString *tagText = WXEscapeCSVField([(NSArray *)row[@"tags"] componentsJoinedByString:@"/"]);
        NSInteger meters = [row[@"meters"] integerValue];
        NSString *tier = WXEscapeCSVField([settings levelForMeters:meters][@"name"] ?: @"普通会员");
        [csv appendFormat:@"\"%@\",\"%@\",\"%@\",%ld,%ld,%lu,\"%@\",%lu\n",
         name, wxidEscaped, tagText,
         (long)[row[@"points"] integerValue],
         (long)meters, (unsigned long)[row[@"rank"] integerValue], tier,
         (unsigned long)[row[@"redemptionCount"] unsignedIntegerValue]];
    }
    [csv appendString:@"\n--- 流水明细 ---\n时间,客户名称,识别码(wxid),积分变化,米数变化,说明\n"];
    NSDateFormatter *stampFmt = WXStoreDateFormatter(@"yyyy-MM-dd HH:mm:ss");
    for (NSDictionary *row in snapshot) {
        NSString *wxid = row[@"wxid"] ?: @"";
        NSString *name = WXEscapeCSVField([self aliasForWxid:wxid]);
        NSString *wxidEscaped = WXEscapeCSVField(wxid);
        for (NSDictionary *r in (NSArray *)row[@"records"]) {
            if (![r isKindOfClass:[NSDictionary class]] || [r[@"reversed"] boolValue]) continue;
            NSString *dateText = [r[@"stamp"] isKindOfClass:[NSNumber class]]
                ? [stampFmt stringFromDate:[NSDate dateWithTimeIntervalSince1970:[r[@"stamp"] doubleValue]]]
                : ([r[@"date"] isKindOfClass:[NSString class]] ? r[@"date"] : @"");
            NSString *note = WXEscapeCSVField(r[@"note"]);
            [csv appendFormat:@"%@,\"%@\",\"%@\",%ld,%ld,\"%@\"\n",
             WXEscapeCSVField(dateText), name, wxidEscaped,
             (long)[r[@"delta"] integerValue],
             (long)[r[@"meters"] integerValue], note];
        }
    }

    NSString *exportDir = [NSTemporaryDirectory() stringByAppendingPathComponent:[[NSUUID UUID] UUIDString]];
    [[NSFileManager defaultManager] createDirectoryAtPath:exportDir withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *path = [exportDir stringByAppendingPathComponent:@"WeChatPoints_积分表.csv"];
    if (![csv writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil]) return nil;
    [self appendOpLog:@"导出数据" detail:@"CSV 积分表（含客户名称/识别码/标签）"];
    return path;
}

- (NSString *)exportTextPath {
    [self flush];
    [_lock lock];
    NSArray *keys = [[self sortedKeys_unlocked] copy];
    NSMutableArray<NSDictionary *> *snapshot = [NSMutableArray arrayWithCapacity:keys.count];
    NSUInteger rank = 1;
    for (NSString *k in keys) {
        NSDictionary *b = _db[k] ?: @{};
        [snapshot addObject:@{
            @"wxid": k ?: @"",
            @"alias": b[@"alias"] ?: @"",
            @"points": b[@"points"] ?: @(0),
            @"meters": b[@"meters"] ?: @(0),
            @"redemptionCount": b[@"redemptionCount"] ?: @0,
            @"referralCount": b[@"referralCount"] ?: @0,
            @"rank": @(rank++),
            @"records": [b[@"records"] isKindOfClass:[NSArray class]] ? [b[@"records"] copy] : @[]
        }];
    }
    [_lock unlock];

    WXSettings *settings = [WXSettings shared];
    NSUInteger totalCount = snapshot.count;
    NSMutableString *txt = [NSMutableString string];
    [txt appendFormat:@"微信会员积分数据导出\n导出时间：%@\n共 %lu 位客户\n\n========== 客户明细 ==========\n\n",
     [self nowString], (unsigned long)totalCount];
    for (NSDictionary *row in snapshot) {
        NSString *wxid = row[@"wxid"] ?: @"";
        NSString *name = [row[@"alias"] isKindOfClass:[NSString class]] && [row[@"alias"] length] > 0
            ? row[@"alias"]
            : ([wxid hasPrefix:@"__"] ? [@"未识别客户(占位) " stringByAppendingString:wxid] : [WXContactHelper displayNameForWxid:wxid]);
        NSInteger pts = [row[@"points"] integerValue];
        NSInteger meters = [row[@"meters"] integerValue];
        NSDictionary *lv = [settings levelForMeters:meters];
        NSUInteger rCount = [row[@"referralCount"] unsignedIntegerValue];
        [txt appendFormat:@"【%@】\n当前积分：%ld\n累计净采购：%ld 米\n当前等级：%@\n等级福利：%@\n礼品兑换：%lu 次\n排名：第 %lu 名 / 共 %lu 人\n",
         name, (long)pts, (long)meters, lv[@"name"] ?: @"—", lv[@"benefit"] ?: @"—",
         (unsigned long)[row[@"redemptionCount"] unsignedIntegerValue],
         (unsigned long)[row[@"rank"] unsignedIntegerValue], (unsigned long)totalCount];
        if (rCount > 0) [txt appendFormat:@"推荐伙伴：%lu 人\n", (unsigned long)rCount];
        [txt appendString:@"最近流水：\n"];
        NSArray *recs = row[@"records"];
        NSUInteger limit = MIN((NSUInteger)8, recs.count);
        if (limit == 0) {
            [txt appendString:@"（暂无记录）\n"];
        } else {
            for (NSUInteger i = 0; i < limit; i++) {
                NSDictionary *r = recs[i];
                if (![r isKindOfClass:[NSDictionary class]]) continue;
                [txt appendFormat:@"%@  %+ld分  %ld米  %@\n",
                 r[@"date"] ?: @"", (long)[r[@"delta"] integerValue], (long)[r[@"meters"] integerValue], r[@"note"] ?: @""];
            }
        }
        [txt appendString:@"\n------------------------\n\n"];
    }
    NSString *exportDir = [NSTemporaryDirectory() stringByAppendingPathComponent:[[NSUUID UUID] UUIDString]];
    [[NSFileManager defaultManager] createDirectoryAtPath:exportDir withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *path = [exportDir stringByAppendingPathComponent:@"WeChatPoints_完整报告.txt"];
    if (![txt writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil]) return nil;
    [self appendOpLog:@"导出数据" detail:@"完整报告"];
    return path;
}

#pragma mark - 备份 / 恢复 / 清空

- (NSString *)backupDirectory {
    NSString *dir = [[self dataDirectory] stringByAppendingPathComponent:@"backups"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir
                              withIntermediateDirectories:YES attributes:nil error:nil];
    return dir;
}

- (NSString *)backupWithFileName_unlocked {
    NSArray *seen = [self readCloudSeenIDs_unlocked].array;
    if (!seen) return nil;
    BOOL checkpointsValid = NO;
    NSDictionary *checkpoints = [self readCloudCheckpoints_unlockedValid:&checkpointsValid];
    if (!checkpointsValid) return nil;
    NSDictionary *snapshot = @{@"schema":@"wxpoints.backup.v2", @"ledger":_db, @"aliases":[self mergedMap_unlocked],
        @"cloudCheckpoints":checkpoints, @"cloudSeen":seen};
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:snapshot
        format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
    return [self saveBackup_unlocked:data];
}

- (BOOL)backup_unlocked {
    return [self backupWithFileName_unlocked].length > 0;
}

- (NSString *)saveBackup_unlocked:(NSData *)data {
    if (!data.length) return nil;
    NSDateFormatter *f = WXStoreDateFormatter(@"yyyyMMdd_HHmmss_SSS");
    NSString *name = [NSString stringWithFormat:@"backup_%@_%@.plist", [f stringFromDate:[NSDate date]], [NSUUID UUID].UUIDString];
    NSString *dst = [[self backupDirectory] stringByAppendingPathComponent:name];
    if (![data writeToFile:dst atomically:YES]) return nil;

    // 只留最近 10 份（每日+升级备份，多留几份更安全）
    NSArray *files = [self backupFiles];
    if (files.count > 10) {
        for (NSUInteger i = 10; i < files.count; i++) {
            if ([files[i] isEqualToString:name]) continue;
            [[NSFileManager defaultManager] removeItemAtPath:
             [[self backupDirectory] stringByAppendingPathComponent:files[i]] error:nil];
        }
    }
    return name;
}

- (NSArray<NSString *> *)backupFiles {
    NSArray *raw = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:[self backupDirectory] error:nil] ?: @[];
    NSArray *plist = [raw filteredArrayUsingPredicate:
                      [NSPredicate predicateWithFormat:@"pathExtension == 'plist'"]];
    return [plist sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
        return [b compare:a];   // 时间倒序（文件名含时间戳）
    }];
}

- (BOOL)restoreFromBackup:(NSString *)fileName {
    if (![[self backupFiles] containsObject:fileName ?: @""]) return NO;
    NSString *path = [[self backupDirectory] stringByAppendingPathComponent:fileName];
    NSData *data = [NSData dataWithContentsOfFile:path];
    if (!data) return NO;
    NSDictionary *d = [NSPropertyListSerialization propertyListWithData:data
                                                                options:NSPropertyListMutableContainers
                                                                 format:NULL error:nil];
    if (![d isKindOfClass:[NSDictionary class]]) return NO;
    BOOL versioned = [d[@"schema"] isEqual:@"wxpoints.backup.v2"];
    NSDictionary *ledger = versioned ? d[@"ledger"] : d;
    NSDictionary *rawAliases = versioned ? d[@"aliases"] : nil;
    NSDictionary *backupCheckpoints = versioned ? d[@"cloudCheckpoints"] : nil;
    NSArray *backupSeen = versioned ? d[@"cloudSeen"] : nil;
    BOOL backupFenced = NO;
    if (!WXValidateBackupModule(@"ledger", ledger)) return NO;
    if (versioned && (!WXBackupMatches(rawAliases, @{@"*":NSString.class}, 0) ||
                      !WXIsValidCloudCheckpoints(backupCheckpoints, &backupFenced) ||
                      !WXBackupMatches(backupSeen, @[NSString.class], 0))) {
        return NO;
    }
    WXSyncService *sync = WXSyncService.sharedService;
    BOOL configured = [sync hasRepKey];
    if (!versioned && configured) return NO;
    NSUInteger syncPending = 0;
    BOOL outboxValid = [sync getPendingCount:&syncPending];
    NSString *configuredScope = configured ? WXConfiguredPullScopeKey(sync) : nil;

    [_lock lock];
    NSDictionary *orders = [WXOrderStore readStateAtPath:[self orderStatePath] error:nil];
    if (!orders || [orders[@"orders"] count] || WXMemberRecoveryBlocked() ||
        [NSFileManager.defaultManager fileExistsAtPath:[self fileTransactionPath]]) {
        [_lock unlock];
        return NO;
    }
    BOOL checkpointsValid = NO;
    NSDictionary *checkpoints = [self readCloudCheckpoints_unlockedValid:&checkpointsValid];
    NSMutableOrderedSet<NSString *> *currentSeenOrdered = [self readCloudSeenIDs_unlocked];
    NSDictionary *queued = [self pendingTransactionSyncOperations];
    if (!checkpointsValid || !currentSeenOrdered || !queued) {
        [_lock unlock];
        return NO;
    }
    BOOL currentFenced = NO;
    WXIsValidCloudCheckpoints(checkpoints, &currentFenced);
    BOOL currentHasCloudCursor = checkpoints.count > 0 && !currentFenced;

    NSMutableOrderedSet<NSString *> *mergedSeen = nil;
    NSDictionary<NSString *, NSNumber *> *restoredCheckpoints = nil;
    if (versioned) {
        BOOL backupHasCloudCursor = backupCheckpoints.count > 0 && !backupFenced;
        BOOL linked = configured || currentHasCloudCursor || backupHasCloudCursor ||
            currentSeenOrdered.count > 0 || backupSeen.count > 0;
        BOOL hasPendingQueue = linked && (!outboxValid || syncPending > 0 || queued.count > 0);
        BOOL validConfiguredSource = !configured ||
            (!backupFenced && backupCheckpoints.count == 1 && configuredScope.length > 0 && backupCheckpoints[configuredScope] != nil);
        NSSet *currentSeenSet = currentSeenOrdered.set;
        NSSet *backupSeenSet = [NSSet setWithArray:backupSeen];
        BOOL emptyDevice = !_db.count && !checkpoints.count && !currentSeenOrdered.count;
        BOOL markerExists = [NSFileManager.defaultManager fileExistsAtPath:[self clearBackupMarkerPath]];
        NSDictionary *clearMarker = markerExists ? [NSDictionary dictionaryWithContentsOfFile:[self clearBackupMarkerPath]] : nil;
        NSString *markedClearFile = [clearMarker isKindOfClass:NSDictionary.class] && [clearMarker[@"file"] isKindOfClass:NSString.class]
            ? clearMarker[@"file"] : nil;
        if (markerExists && !markedClearFile.length) {
            [_lock unlock];
            return NO;
        }
        BOOL emptyClearedRestore = emptyDevice && markedClearFile.length > 0 && [fileName isEqualToString:markedClearFile];
        BOOL sameSourceAndWatermark = (emptyDevice && (linked || markerExists))
            ? emptyClearedRestore
            : ([checkpoints isEqual:backupCheckpoints] && [currentSeenSet isSubsetOfSet:backupSeenSet]);
        BOOL hasPostBackupMutations = linked && !emptyClearedRestore &&
            WXLedgerHasPostBackupMutations(_db, [self mergedMap_unlocked], ledger, rawAliases);
        if (hasPendingQueue || !validConfiguredSource || !sameSourceAndWatermark || hasPostBackupMutations) {
            [_lock unlock];
            return NO;
        }
        mergedSeen = [NSMutableOrderedSet orderedSetWithArray:backupSeen];
        [mergedSeen unionOrderedSet:currentSeenOrdered];
        NSMutableDictionary<NSString *, NSNumber *> *mergedCursors = [backupCheckpoints mutableCopy];
        for (NSString *scopeKey in checkpoints) {
            if (!mergedCursors[scopeKey] || [checkpoints[scopeKey] longLongValue] > [mergedCursors[scopeKey] longLongValue]) {
                mergedCursors[scopeKey] = checkpoints[scopeKey];
            }
        }
        restoredCheckpoints = [mergedCursors copy];
    } else {
        // Legacy snapshots lack cloud proof; allow offline restore only when Rep-Key is not configured, fencing future sync until reconciled.
        mergedSeen = [currentSeenOrdered mutableCopy];
        restoredCheckpoints = @{@"unverifiedRestore":@0};
    }

    NSDictionary *previousAliases = versioned ? rawAliases : [self mergedMap_unlocked];
    NSMutableDictionary *aliases = [NSMutableDictionary dictionary];
    for (NSString *source in previousAliases) {
        id target = previousAliases[source];
        if (!ledger[source] && [target isKindOfClass:[NSString class]] && ledger[target] && ![source isEqualToString:target]) {
            aliases[source] = target;
        }
    }
    NSString *dbPath = [self plistPath], *mapPath = [self mergedMapPath];
    NSString *seenPath = [self cloudSeenPath], *cursorPath = [self cloudCheckpointPath];
    NSData *db = WXStorePlist(ledger), *map = WXStorePlist(aliases);
    NSData *seenData = WXStorePlist(mergedSeen.array ?: @[]);
    BOOL writeCursor = !versioned || restoredCheckpoints.count > 0 || [NSFileManager.defaultManager fileExistsAtPath:cursorPath];
    NSData *cursorData = writeCursor ? WXStorePlist(restoredCheckpoints) : nil;
    NSArray *paths = writeCursor ? @[dbPath, mapPath, seenPath, cursorPath] : @[dbPath, mapPath, seenPath];
    BOOL saved = db && map && seenData && (!writeCursor || cursorData) && [self backup_unlocked] &&
        [self commitFiles_unlocked:paths preferences:@[] apply:^BOOL{
            return [db writeToFile:dbPath options:NSDataWritingAtomic error:nil] &&
                [map writeToFile:mapPath options:NSDataWritingAtomic error:nil] &&
                [seenData writeToFile:seenPath options:NSDataWritingAtomic error:nil] &&
                (!writeCursor || [cursorData writeToFile:cursorPath options:NSDataWritingAtomic error:nil]);
        } error:nil];
    if (!saved) { [_lock unlock]; return NO; }
    [[NSFileManager defaultManager] removeItemAtPath:[self clearBackupMarkerPath] error:nil];
    [_db setDictionary:ledger];
    self.mergedMap = aliases;
    self.cloudSeenIDs = mergedSeen;
    self.dirty = NO;
    [self ledgerChanged_unlocked];
    [self publishLedgerChange_unlocked];
    [self appendOpLog_unlocked:@"恢复备份" detail:fileName];
    [_lock unlock];
    return YES;
}


- (NSString *)exportFullBackupPackageWithPassword:(NSString *)password error:(NSError **)error {
    BOOL configured = [WXSyncService.sharedService hasRepKey];
    [_lock lock];
    if ([NSFileManager.defaultManager fileExistsAtPath:[self fileTransactionPath]]) {
        [_lock unlock];
        if (error) *error = WXStoreError(@"有未完成的恢复，暂不能导出。");
        return nil;
    }
    BOOL checkpointsValid = NO;
    NSDictionary *checkpoints = [self readCloudCheckpoints_unlockedValid:&checkpointsValid];
    NSArray *seen = [self readCloudSeenIDs_unlocked].array;
    if (!checkpointsValid || !seen || (configured && (!checkpoints.count || checkpoints[@"unverifiedRestore"]))) {
        [_lock unlock];
        if (error) *error = WXStoreError(@"请先核对云端账本并完成一次同步，再导出备份。");
        return nil;
    }
    NSMutableDictionary *bundle = [@{
        @"schema":@"wxmember.fullbackup.v2", @"version":kWXPluginVersion, @"createdAt":NSDate.date,
        @"ledger":_db, @"aliases":[self mergedMap_unlocked], @"pendingClaims":[self pendingClaimWxids_unlocked],
        @"cloudCheckpoints":checkpoints, @"cloudSeen":seen
    } mutableCopy];
    WXFreightStore *freight = WXFreightStore.shared;
    @synchronized (freight) {
        @synchronized ([WXRepCommon class]) {
            NSString *settingsPath = [WXSettings.shared settingsPath];
            NSString *freightPath = [freight storeFilePath];
            NSFileManager *fm = NSFileManager.defaultManager;
            for (NSString *key in @[@"settingsData", @"freightData"]) {
                NSString *path = [key isEqualToString:@"settingsData"] ? settingsPath : freightPath;
                NSError *readError = nil;
                NSData *data = [NSData dataWithContentsOfFile:path options:0 error:&readError];
                if (data) bundle[key] = data;
                else if ([fm fileExistsAtPath:path] || readError.code != NSFileReadNoSuchFileError) {
                    [_lock unlock];
                    if (error) *error = readError ?: WXStoreError(@"无法读取全量备份的模块文件。");
                    return nil;
                }
            }
            if ([fm fileExistsAtPath:[WXRepCommon followupPath]]) {
                NSDictionary *repurchase = [NSDictionary dictionaryWithContentsOfFile:[WXRepCommon followupPath]];
                if (!repurchase) {
                    [_lock unlock];
                    if (error) *error = WXStoreError(@"无法读取复购文件，未导出。");
                    return nil;
                }
                bundle[@"repurchase"] = WXPortableRepurchaseData(repurchase);
            }
        }
    }
    NSMutableDictionary *prefs = [NSMutableDictionary dictionary];
    for (NSString *key in WXBackupPreferenceKeys()) {
        id value = [NSUserDefaults.standardUserDefaults objectForKey:key];
        if (value) prefs[key] = value;
    }
    NSDictionary *orders = [WXOrderStore readStateAtPath:[self orderStatePath] error:error];
    if (!orders) { [_lock unlock]; return nil; }
    bundle[@"orders_module"] = orders;
    bundle[@"extraPrefs"] = prefs;
    NSData *payload = WXStorePlist(bundle);
    NSUInteger customers = _db.count;
    [_lock unlock];

    NSData *encrypted = WXBackupCrypt(payload, password, YES, error);
    if (!encrypted) return nil;
    NSString *stamp = [WXStoreDateFormatter(@"yyyyMMdd_HHmm") stringFromDate:NSDate.date];
    NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    if (![NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:error]) return nil;
    NSString *fileName = [NSString stringWithFormat:@"微信会员全量备份_%@.wxbackup", stamp];
    NSString *path = [dir stringByAppendingPathComponent:fileName];
    if (![encrypted writeToFile:path options:NSDataWritingAtomic error:error]) {
        [NSFileManager.defaultManager removeItemAtPath:dir error:nil];
        return nil;
    }
    [self appendOpLog:@"全量加密备份" detail:[NSString stringWithFormat:@"%@（%lu 位客户）", fileName, (unsigned long)customers]];
    return path;
}

- (BOOL)importFullBackupPackageFromURL:(NSURL *)url password:(NSString *)password error:(NSError **)error {
    if (!url.isFileURL) {
        if (error) *error = WXStoreError(@"未选择本机备份文件。");
        return NO;
    }
    BOOL accessed = [url startAccessingSecurityScopedResource];
    id size = nil;
    BOOL readable = [url getResourceValue:&size forKey:NSURLFileSizeKey error:error];
    NSData *raw = readable && [size isKindOfClass:NSNumber.class] && [size unsignedLongLongValue] <= WXBackupMaxBytes
        ? [NSData dataWithContentsOfURL:url options:NSDataReadingMappedIfSafe error:error] : nil;
    if (accessed) [url stopAccessingSecurityScopedResource];
    if (!raw.length || raw.length > WXBackupMaxBytes) {
        if (error && !*error) *error = WXStoreError(@"备份为空、无法读取或超过大小上限。");
        return NO;
    }
    BOOL encrypted = raw.length >= sizeof(WXBackupMagic) &&
        memcmp(raw.bytes, WXBackupMagic, sizeof(WXBackupMagic)) == 0;
    NSData *payload = encrypted ? WXBackupCrypt(raw, password, NO, error) : raw;
    if (!payload) return NO;
    id parsed = [NSPropertyListSerialization propertyListWithData:payload options:NSPropertyListMutableContainers format:NULL error:error];
    NSString *schema = encrypted ? @"wxmember.fullbackup.v2" : @"wxmember.fullbackup.v1";
    if (![parsed isKindOfClass:NSDictionary.class] || ![parsed[@"schema"] isEqual:schema]) {
        if (error) *error = WXStoreError(@"备份版本无法识别，未执行恢复。");
        return NO;
    }
    NSDictionary *ledger = parsed[@"ledger"];
    NSDictionary *aliases = parsed[@"aliases"] ?: @{};
    NSArray *pending = parsed[@"pendingClaims"] ?: @[];
    NSDictionary *prefs = parsed[@"extraPrefs"] ?: @{};
    NSDictionary *checkpoints = parsed[@"cloudCheckpoints"] ?: @{};
    NSArray *seen = parsed[@"cloudSeen"] ?: @[];
    NSDictionary *prefSchema = @{
        @"WXP_MonthlyMetersGoal":NSNumber.class, @"WXP_MonthlyFreightBudgetCents":NSNumber.class,
        @"WXFreightDefaultExpiration":NSString.class, @"WXFreightDefaultCustomDay":NSDate.class,
        @"WXP_AppLockGraceMinutes":NSNumber.class, WXOrderParamsPreference:[WXOrderStore parameterSchema]
    };
    NSDictionary *packageOrders = parsed[@"orders_module"];
    if ((packageOrders && (!encrypted || ![WXOrderStore validateBackupState:packageOrders])) ||
        ([prefs isKindOfClass:NSDictionary.class] && prefs[WXOrderParamsPreference] &&
            (!encrypted || ![WXOrderStore validParameters:prefs[WXOrderParamsPreference]]))) {
        if (error) *error = WXOrderFailure(@"备份内订单模块或订单参数无效。");
        return NO;
    }
    if (!WXValidateBackupModule(@"ledger", ledger) || !WXBackupMatches(aliases, @{@"*":NSString.class}, 0) ||
        !WXBackupMatches(pending, @[NSString.class], 0) || !WXBackupMatches(prefs, prefSchema, 0) ||
        !WXBackupMatches(checkpoints, @{@"*":NSNumber.class}, 0) || !WXBackupMatches(seen, @[NSString.class], 0) ||
        (!encrypted && (checkpoints.count || seen.count))) {
        if (error) *error = WXStoreError(@"备份包含无效账本、同步进度或插件偏好，未执行恢复。");
        return NO;
    }
    for (NSString *key in aliases) {
        if (ledger[key] || !ledger[aliases[key]] || [key isEqualToString:aliases[key]]) {
            if (error) *error = WXStoreError(@"备份中的客户合并映射无效。");
            return NO;
        }
    }
    BOOL backupFenced = NO;
    if (!WXIsValidCloudCheckpoints(checkpoints, &backupFenced)) {
        if (error) *error = WXStoreError(@"备份的同步来源或进度无效。");
        return NO;
    }
    NSDictionary *packageFreight = nil;
    for (NSString *key in @[@"freightData", @"settingsData"]) {
        NSData *data = parsed[key];
        if (!data) continue;
        NSDictionary *module = [data isKindOfClass:NSData.class]
            ? [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:nil] : nil;
        if (!WXValidateBackupModule([key isEqual:@"freightData"] ? @"freight" : @"settings", module)) {
            if (error) *error = WXStoreError(@"备份中的运费账户或插件配置格式无效。");
            return NO;
        }
        if ([key isEqual:@"freightData"]) packageFreight = module;
    }
    id repurchaseObject = parsed[@"repurchase"];
    NSDictionary *repurchase = [repurchaseObject isKindOfClass:NSDictionary.class] ? WXPortableRepurchaseData(repurchaseObject) : nil;
    if (repurchaseObject && !WXValidateBackupModule(@"repurchase", repurchase)) {
        if (error) *error = WXStoreError(@"备份中的复购数据格式无效。");
        return NO;
    }
    WXSyncService *sync = WXSyncService.sharedService;
    BOOL configured = [sync hasRepKey];
    NSUInteger syncPending = 0;
    BOOL outboxValid = [sync getPendingCount:&syncPending];
    NSString *configuredScope = configured ? WXConfiguredPullScopeKey(sync) : nil;
    [_lock lock];
    if (WXMemberRecoveryBlocked() || [NSFileManager.defaultManager fileExistsAtPath:[self fileTransactionPath]]) {
        [_lock unlock];
        if (error) *error = WXStoreError(@"本机还有未完成的恢复，暂不能导入全量备份。");
        return NO;
    }
    NSDictionary *currentOrders = [WXOrderStore readStateAtPath:[self orderStatePath] error:error];
    id currentParams = [NSUserDefaults.standardUserDefaults objectForKey:WXOrderParamsPreference];
    if (!currentOrders || ![WXOrderStore backupState:packageOrders coversCurrentState:currentOrders] ||
        (currentParams && prefs[WXOrderParamsPreference] && ![currentParams isEqual:prefs[WXOrderParamsPreference]])) {
        [_lock unlock];
        if (error) *error = WXOrderFailure(@"订单、常用产品或参数与本机不一致，已拒绝覆盖。");
        return NO;
    }
    BOOL checkpointsValid = NO;
    NSDictionary *currentCheckpoints = [self readCloudCheckpoints_unlockedValid:&checkpointsValid];
    NSMutableOrderedSet<NSString *> *currentSeenOrdered = [self readCloudSeenIDs_unlocked];
    NSDictionary *queued = [self pendingTransactionSyncOperations];
    if (!checkpointsValid || !currentSeenOrdered || !queued || !outboxValid) {
        [_lock unlock];
        if (error) *error = WXStoreError(@"本机同步或待处理队列文件异常，请先核对账本。");
        return NO;
    }
    if (syncPending > 0 || queued.count > 0) {
        [_lock unlock];
        if (error) *error = WXStoreError(@"本机还有待同步操作，处理完后才能恢复全量备份。");
        return NO;
    }
    BOOL currentFenced = NO;
    WXIsValidCloudCheckpoints(currentCheckpoints, &currentFenced);
    BOOL currentHasCloudCursor = currentCheckpoints.count > 0 && !currentFenced;
    BOOL backupHasCloudCursor = checkpoints.count > 0 && !backupFenced;
    NSSet *currentSeen = currentSeenOrdered.set;
    NSSet *packageSeen = [NSSet setWithArray:seen];
    WXFreightStore *freight = WXFreightStore.shared;
    NSMutableOrderedSet<NSString *> *mergedSeen = [NSMutableOrderedSet orderedSetWithArray:seen];
    [mergedSeen unionOrderedSet:currentSeenOrdered];
    // Old packages cannot prove where the cloud ledger starts. Offline restore is allowed, but never automatically pulls history.
    NSDictionary *restoredCheckpoints = encrypted ? checkpoints : @{@"unverifiedRestore":@0};
    NSMutableDictionary *writes = [@{
        [self plistPath]:WXStorePlist(ledger) ?: NSNull.null,
        [self mergedMapPath]:WXStorePlist(aliases) ?: NSNull.null,
        [self pendingClaimPath]:WXStorePlist(pending) ?: NSNull.null,
        [self cloudSeenPath]:WXStorePlist(mergedSeen.array ?: @[]) ?: NSNull.null,
        [self cloudCheckpointPath]:WXStorePlist(restoredCheckpoints) ?: NSNull.null
    } mutableCopy];
    if (packageOrders) writes[[self orderStatePath]] = WXStorePlist(packageOrders) ?: NSNull.null;
    if (parsed[@"freightData"]) writes[[freight storeFilePath]] = parsed[@"freightData"];
    if (parsed[@"settingsData"]) writes[[WXSettings defaultSettingsPath]] = parsed[@"settingsData"];
    NSString *repurchasePath = repurchase ? [WXRepCommon followupPath] : nil;
    NSMutableDictionary *files = [NSMutableDictionary dictionary];
    for (NSString *path in writes) {
        if (![writes[path] isKindOfClass:NSData.class]) {
            [_lock unlock];
            if (error) *error = WXStoreError(@"无法准备恢复数据。");
            return NO;
        }
        files[path] = @{@"data":writes[path]};
    }
    NSMutableDictionary *prefValues = [NSMutableDictionary dictionary];
    for (NSString *key in prefs) prefValues[key] = @{@"value":prefs[key]};
    BOOL committed = NO;
    @synchronized (freight) {
        NSString *freightPath = [freight storeFilePath];
        NSError *freightReadErr = nil;
        NSData *curFreightData = [NSData dataWithContentsOfFile:freightPath options:0 error:&freightReadErr];
        BOOL freightMissing = !curFreightData && [freightReadErr.domain isEqualToString:NSCocoaErrorDomain] &&
            freightReadErr.code == NSFileReadNoSuchFileError;
        NSDictionary *currentFreight = freightMissing ? @{@"accounts":@{}, @"operations":@{}}
            : (curFreightData ? [NSPropertyListSerialization propertyListWithData:curFreightData options:0 format:NULL error:nil] : nil);
        if (!freightMissing && !WXValidateBackupModule(@"freight", currentFreight)) {
            [_lock unlock];
            if (error) *error = WXStoreError(@"本机运费账户文件异常，请先核对账本。");
            return NO;
        }
        BOOL curFreightEmpty = WXFreightIsEmpty(currentFreight);
        BOOL emptyDevice = !_db.count && !currentCheckpoints.count && !currentSeen.count && curFreightEmpty;
        BOOL linkedLedger = configured || currentSeen.count > 0 || currentHasCloudCursor ||
            seen.count > 0 || backupHasCloudCursor;
        BOOL validConfiguredSource = !configured ||
            (!backupFenced && checkpoints.count == 1 && configuredScope.length > 0 && checkpoints[configuredScope] != nil);
        BOOL sameWatermark = [currentCheckpoints isEqual:checkpoints] && [currentSeen isSubsetOfSet:packageSeen];
        BOOL hasNewerLocalState = !emptyDevice &&
            (WXLedgerHasPostBackupMutations(_db, [self mergedMap_unlocked], ledger, aliases) ||
             WXFreightHasPostBackupMutations(currentFreight, packageFreight));
        if (!validConfiguredSource ||
            (!encrypted && linkedLedger) ||
            (encrypted && !emptyDevice && !sameWatermark) ||
            hasNewerLocalState) {
            [_lock unlock];
            if (error) *error = WXStoreError(@"备份与本机账本或同步进度不一致（如目标机游标领先或存在较新未对账流水），已拒绝覆盖。请先对账后再试。");
            return NO;
        }
        if (!emptyDevice && ![self backup_unlocked]) {
            [_lock unlock];
            if (error) *error = WXStoreError(@"恢复前自动备份失败，未执行覆盖。");
            return NO;
        }
        @synchronized ([WXRepCommon class]) {
            if (repurchase) {
                NSMutableDictionary *restored = [repurchase mutableCopy];
                NSDictionary *localAI = [WXRepCommon readOwnStore][@"ai"];
                if ([localAI isKindOfClass:NSDictionary.class]) restored[@"ai"] = localAI;
                NSData *repurchaseData = WXStorePlist(restored);
                if (!repurchaseData) {
                    [_lock unlock];
                    if (error) *error = WXStoreError(@"无法准备复购数据。");
                    return NO;
                }
                writes[repurchasePath] = repurchaseData;
                files[repurchasePath] = @{@"data":repurchaseData};
            }
            NSString *stagingPath = [self restoreStagingPath];
            NSData *staged = WXStorePlist(@{@"files":files, @"prefs":prefValues});
            __block NSError *transactionError = nil;
            WXSettings *settings = WXSettings.shared;
            committed = [settings performBackupRestoreWithSettingsLock:^BOOL{
                NSError *failure = nil;
                BOOL saved = [staged writeToFile:stagingPath
                    options:NSDataWritingAtomic | NSDataWritingFileProtectionCompleteUntilFirstUserAuthentication error:&failure] &&
                    [self commitFiles_unlocked:writes.allKeys preferences:prefs.allKeys apply:^BOOL{
                        NSDictionary *onDisk = [NSDictionary dictionaryWithContentsOfFile:stagingPath];
                        return [onDisk isEqual:@{@"files":files, @"prefs":prefValues}] && [self applyFileSnapshot:onDisk];
                    } error:&failure];
                if (parsed[@"settingsData"]) {
                    if (saved) [settings loadImportedSettings];
                    else [settings load];
                }
                transactionError = failure;
                return saved;
            }];
            if (!committed && error) *error = transactionError ?: WXStoreError(@"无法安全暂存备份数据，未执行恢复。");
            [NSFileManager.defaultManager removeItemAtPath:stagingPath error:nil];
            if (committed && repurchase) {
                [WXRepCommon invalidateCaches];
                [WXRepCommon readOwnStore]; // Refresh the recovery copy after the transaction commits.
            }
        }
    }
    if (committed) {
        [[NSFileManager defaultManager] removeItemAtPath:[self clearBackupMarkerPath] error:nil];
        [_db setDictionary:ledger];
        self.mergedMap = [aliases mutableCopy];
        self.cloudSeenIDs = mergedSeen;
        self.dirty = NO;
        [self ledgerChanged_unlocked];
        [self appendOpLog_unlocked:@"导入全量备份" detail:url.lastPathComponent ?: @"backup.wxbackup"];
        [self publishLedgerChange_unlocked];
    }
    [_lock unlock];
    if (!committed) return NO;
    if (parsed[@"freightData"]) [freight notifyDidChange];
    if (repurchase) [WXRepurchaseEngine invalidate];
    dispatch_async(dispatch_get_main_queue(), ^{
        [NSNotificationCenter.defaultCenter postNotificationName:@"WXMemberLevelsDidChange" object:nil];
        [NSNotificationCenter.defaultCenter postNotificationName:@"WXRepFollowChangedNotification" object:nil];
    });
    return YES;
}

- (BOOL)deleteBackupFile:(NSString *)fileName {
    if (fileName.length == 0) return NO;
    if (![[self backupFiles] containsObject:fileName]) return NO;
    NSString *path = [[self backupDirectory] stringByAppendingPathComponent:fileName];
    if (![[NSFileManager defaultManager] fileExistsAtPath:path]) return NO;
    BOOL ok = [[NSFileManager defaultManager] removeItemAtPath:path error:nil];
    if (ok) {
        NSDictionary *marker = [NSDictionary dictionaryWithContentsOfFile:[self clearBackupMarkerPath]];
        if ([marker isKindOfClass:NSDictionary.class] && [marker[@"file"] isEqual:fileName]) {
            [[NSFileManager defaultManager] removeItemAtPath:[self clearBackupMarkerPath] error:nil];
        }
        [self appendOpLog:@"删除备份" detail:fileName];
    }
    return ok;
}

- (BOOL)clearAllData {
    [_lock lock];
    NSDictionary *orders = [WXOrderStore readStateAtPath:[self orderStatePath] error:nil];
    if (!orders || [orders[@"orders"] count]) { [_lock unlock]; return NO; }
    NSString *preClearBackup = [self backupWithFileName_unlocked];
    NSData *markerData = preClearBackup.length ? WXStorePlist(@{@"file":preClearBackup}) : nil;
    if (!markerData || ![markerData writeToFile:[self clearBackupMarkerPath] options:NSDataWritingAtomic error:nil]) {
        [_lock unlock];
        return NO;
    }
    if (![self replaceDatabase_unlocked:@{} aliases:@{}]) {
        [[NSFileManager defaultManager] removeItemAtPath:[self clearBackupMarkerPath] error:nil];
        [_lock unlock];
        return NO;
    }
    [[NSFileManager defaultManager] removeItemAtPath:[self csvPath] error:nil];
    [[NSFileManager defaultManager] removeItemAtPath:[self cloudSeenPath] error:nil];
    [[NSFileManager defaultManager] removeItemAtPath:[self cloudCheckpointPath] error:nil];
    [[NSFileManager defaultManager] removeItemAtPath:[self transactionSyncPath] error:nil];
    [[NSFileManager defaultManager] removeItemAtPath:[self pendingClaimPath] error:nil];
    _cloudSeenIDs = nil;
    [self appendOpLog_unlocked:@"清空数据" detail:@"已自动备份，可从备份恢复"];
    [_lock unlock];
    [[WXSyncService sharedService] clearOutbox];
    [[WXSyncService sharedService] resetPullCursor];
    return YES;
}

- (BOOL)factoryResetAllLocalData {
    [_lock lock];
    if (WXMemberRecoveryBlocked()) { [_lock unlock]; return NO; }
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *dir = [self dataDirectory];
    NSArray<NSString *> *items = [fm contentsOfDirectoryAtPath:dir error:nil];
    for (NSString *name in items) {
        [fm removeItemAtPath:[dir stringByAppendingPathComponent:name] error:nil];
    }
    [_db removeAllObjects];
    self.mergedMap = [NSMutableDictionary dictionary];
    _cloudSeenIDs = nil;
    self.cachedOperationLogs = @[];
    self.dirty = NO;
    BOOL ok = [self writeDatabase_unlockedWithNotification:YES];
    [self writeBootstrapVersion];
    [_lock unlock];

    [[WXSyncService sharedService] factoryResetSyncDefaults];
    [[WXSettings shared] resetDefaults];
    [[WXAppLock shared] removePassword];
    [WXRepCommon factoryResetAllData];

    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    NSDictionary *all = [ud dictionaryRepresentation];
    for (NSString *k in all) {
        if ([k hasPrefix:@"WXP_"] || [k hasPrefix:@"WXSync"] || [k hasPrefix:@"WXCustom"] || [k hasPrefix:@"WXFreight"]) {
            [ud removeObjectForKey:k];
        }
    }
    [ud synchronize];
    dispatch_async(dispatch_get_main_queue(), ^{
        [NSNotificationCenter.defaultCenter postNotificationName:WXFreightDidChangeNotification object:nil];
    });
    return ok;
}

- (BOOL)replaceDatabase_unlocked:(NSDictionary *)database aliases:(NSDictionary *)aliases {
    NSDictionary *previousAliases = [[self mergedMap_unlocked] copy];
    BOOL changedAliases = ![aliases isEqual:previousAliases];
    if (changedAliases && ![aliases writeToFile:[self mergedMapPath] atomically:YES]) return NO;
    NSDictionary *previous = [_db copy];
    BOOL wasDirty = self.dirty;
    [_db setDictionary:database];
    if (![self writeDatabase_unlockedWithNotification:YES]) {
        [_db setDictionary:previous];
        if (changedAliases) [previousAliases writeToFile:[self mergedMapPath] atomically:YES];
        self.dirty = wasDirty;
        return NO;
    }
    self.mergedMap = [aliases mutableCopy];
    return YES;
}

#pragma mark - 操作日志

- (NSString *)opLogPath {
    return [[self dataDirectory] stringByAppendingPathComponent:@"wxpoints_oplog.plist"];
}

- (NSArray<NSDictionary *> *)operationLogs_unlocked {
    if (!self.cachedOperationLogs) self.cachedOperationLogs = [NSArray arrayWithContentsOfFile:[self opLogPath]] ?: @[];
    return self.cachedOperationLogs;
}

- (NSArray<NSDictionary *> *)operationLogs {
    [_lock lock];
    NSArray *logs = [self operationLogs_unlocked];
    [_lock unlock];
    return logs;
}

- (void)appendOpLog:(NSString *)action detail:(NSString *)detail {
    [_lock lock];
    [self appendOpLog_unlocked:action detail:detail];
    [_lock unlock];
}

- (void)appendOpLog_unlocked:(NSString *)action detail:(NSString *)detail {
    NSMutableArray *logs = [[self operationLogs_unlocked] mutableCopy];
    if (detail.length > 2048) {
        NSRange last = [detail rangeOfComposedCharacterSequenceAtIndex:2047];
        detail = [[detail substringToIndex:last.location] stringByAppendingString:@"…"];
    }
    [logs insertObject:@{ @"date":[self nowString], @"action":action ?: @"", @"detail":detail ?: @"" } atIndex:0];
    if (logs.count > 200) [logs removeObjectsInRange:NSMakeRange(200, logs.count - 200)];
    // 操作日志追加失败也不再静默丢弃：先保留在内存缓存里（本次会话内可见），
    // 再记一条系统日志方便排查；下次写盘成功时会把缓存一起落盘。
    self.cachedOperationLogs = logs;
    if (![logs writeToFile:[self opLogPath] atomically:YES]) {
        NSLog(@"[WeChatPoints] append op log failed: %@ - %@", action, detail);
    }
}

- (void)clearOperationLogs {
    [_lock lock];
    [[NSFileManager defaultManager] removeItemAtPath:[self opLogPath] error:nil];
    self.cachedOperationLogs = nil;
    [self appendOpLog_unlocked:@"清除日志" detail:@"操作日志已清空"];
    [_lock unlock];
}

#pragma mark - 复购提醒

- (NSString *)lastPurchaseDateForWxid:(NSString *)wxid {
    if (wxid.length == 0) return nil;
    [_lock lock];
    wxid = [self resolvedWxidForWxid:wxid];
    NSDictionary *b = _db[wxid];
    NSString *last = nil;
    for (NSDictionary *r in (b[@"records"] ?: @[])) {
        if ([r[@"reversed"] boolValue]) continue;
        NSInteger m = [r[@"meters"] integerValue];
        if (m <= 0) continue;
        NSString *d = r[@"date"];
        if (d.length > 0) { last = d; break; }   // records 最新在前
    }
    [_lock unlock];
    return last;
}

@end
