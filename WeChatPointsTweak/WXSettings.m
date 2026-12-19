//
//  WXSettings.m
//  WeChatPoints
//

#import "WXSettings.h"
#import "WXFreightStore.h"
#import "WXSyncService.h"
#import "WXOrderStore.h"
#import "WXMemberCommand.h"

static NSString *WXNoticeBlocksToTemplate(NSArray<NSDictionary *> *blocks, BOOL spacing);
static NSString *WXNoticeLineWithCustomTitle(NSString *line, NSDictionary *values, NSDictionary *titles);
#import "WXConfig.h"
#import "WXPointsStore.h"
#import "WXContactHelper.h"
#import "../Repurchase/WXRepurchaseCommon.h"
#import "../Repurchase/WXRepurchaseEngine.h"

static NSString * const WXMemberLevelsBackupKey = @"WXMemberCenter.savedMemberLevels";

@interface WXSettings ()
@property (nonatomic, strong) NSRecursiveLock *lock;
@end

@implementation WXSettings

+ (instancetype)shared {
    static WXSettings *inst;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        inst = [[self alloc] init];
        [WXRepCommon setLevelsReader:^NSArray *{ return [inst.levels copy]; }];
    });
    return inst;
}

- (instancetype)init {
    if (self = [super init]) {
        _lock = [NSRecursiveLock new];
        [self load];
    }
    return self;
}

#pragma mark - 默认配置

- (NSDictionary *)defaults {
    return @{
        @"prefix":              kWXRecordPrefix,
        @"addKeywords":         kWXAddKeywords,
        @"subKeywords":         kWXSubKeywords,
        @"queryCommands":       kWXQueryCommands,
        @"exportCommands":      kWXExportCommands,
        @"aliasCommand":        kWXAliasCommand,
        @"settingsCommand":     kWXSettingsCommand,
        @"quickNotes":          kWXDefaultQuickNotes,
        @"levels":              kWXDefaultLevels,
        @"floatingBallEnabled": @(kWXFloatingBallEnabled),
        @"swallowCommand":      @(kWXSwallowCommandMessage),
        @"interceptBeforeSend": @(kWXDefaultInterceptBeforeSend),
        @"verifiedInputReactive": @(kWXDefaultInputReactive),
        @"showReceipt":         @(kWXShowConfirmAlert),
        @"writeCSV":            @(kWXWriteCSV),
        @"duplicateConfirm":    @(kWXDefaultDuplicateConfirm),
        @"duplicateWindowSeconds": @(kWXDefaultDuplicateWindowSeconds),
        @"testMode":            @(kWXDefaultTestMode),
        @"autoFillNotice":      @(kWXAutoFillNotice),
        @"clearCommandInput":   @(kWXClearCommandInput),
        @"noticeTemplate":      kWXDefaultNoticeTemplate,
        @"subNoticeTemplate":   kWXDefaultSubNoticeTemplate,
        @"salutationOptions":   @(WXNoticeSalutationGender),
        @"salutationFallback":  kWXDefaultSalutationFallback,
        @"showRankInNotice":    @(kWXDefaultShowRankInNotice),
        @"noticeRankTitle":     kWXDefaultNoticeRankTitle,
        @"noticeFieldTitles":   @{},
        @"showUpgradeReminder": @(kWXDefaultShowUpgradeReminder),
        @"showMemberLinkInNotice": @(kWXDefaultShowMemberLinkInNotice),
        @"memberLinkTemplate":  kWXDefaultMemberLinkTemplate,
        @"customBlocks":        kWXDefaultCustomBlocks,
        @"repurchaseEnabled":   @(kWXDefaultRepurchaseEnabled),
        @"repurchaseDays":      @(kWXDefaultRepurchaseDays),
        @"schemaVersion":       @(kWXSettingsSchemaVersion),
        @"protectedActions":    [self defaultProtectedActions],
        @"customerTags":        @[@"批发客户", @"零售客户", @"老客户", @"高价值", @"需账期", @"重点维护"],
        @"noticeUseBlocks":     @(kWXDefaultNoticeUseBlocks),
        @"noticeBlocks":        kWXDefaultNoticeBlocks,
        @"subNoticeBlocks":     kWXDefaultSubNoticeBlocks,
        @"sectionOrder":        kWXDefaultSectionOrder,
        @"noticeTemplates":     kWXDefaultNoticeTemplates,
        @"activeTemplateName":  kWXDefaultActiveTemplateName,
        @"blockSpacing":        @(kWXDefaultBlockSpacing),
        @"upgradeReminderTemplate": kWXDefaultUpgradeReminderTemplate,
        @"upgradeBenefitTemplate":  kWXDefaultUpgradeBenefitTemplate
    };
}

#pragma mark - 密码保护动作默认值

- (NSDictionary *)defaultProtectedActions {
    NSMutableDictionary *m = [NSMutableDictionary dictionary];
    for (NSDictionary *a in kWXProtectedActions) {
        if (a[@"key"]) m[a[@"key"]] = a[@"def"] ?: @(NO);
    }
    return m;
}

#pragma mark - 路径

+ (NSString *)defaultSettingsPath {
    NSString *base = NSHomeDirectory();
    if (kWXAppGroupID.length > 0) {
        NSURL *u = [[NSFileManager defaultManager]
                    containerURLForSecurityApplicationGroupIdentifier:kWXAppGroupID];
        if (u) base = u.path;
    }
    NSString *dir = [base stringByAppendingPathComponent:@"Library/WeChatPoints"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir
                              withIntermediateDirectories:YES
                                               attributes:nil
                                                    error:nil];
    return [dir stringByAppendingPathComponent:kWXSettingsPlistName];
}

- (NSString *)settingsPath {
    return [[self class] defaultSettingsPath];
}

#pragma mark - 读写

- (BOOL)performBackupRestoreWithSettingsLock:(BOOL (^)(void))restore {
    [self.lock lock];
    @try { return restore(); }
    @finally { [self.lock unlock]; }
}

static BOOL WXBoolValue(id v, BOOL def) {
    if (!v) return def;
    return [v boolValue];
}

static NSInteger WXIntegerValue(id v, NSInteger def) {
    if (!v) return def;
    return [v integerValue];
}

- (void)load {
    [self.lock lock];
    NSDictionary *defs = [self defaults];
    NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:[self settingsPath]];
    BOOL hadSavedConfig = [d isKindOfClass:[NSDictionary class]] && d.count > 0;
    if (![d isKindOfClass:[NSDictionary class]]) d = @{};

    NSCharacterSet *ws = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    NSString *rawPrefix = [d[@"prefix"] isKindOfClass:[NSString class]] ? [d[@"prefix"] stringByTrimmingCharactersInSet:ws] : @"";
    self.prefix              = rawPrefix.length > 0 ? rawPrefix : defs[@"prefix"];
    self.addKeywords         = [d[@"addKeywords"] isKindOfClass:[NSArray class]] ? d[@"addKeywords"] : defs[@"addKeywords"];
    self.subKeywords         = [d[@"subKeywords"] isKindOfClass:[NSArray class]] ? d[@"subKeywords"] : defs[@"subKeywords"];
    NSArray *queries = [d[@"queryCommands"] isKindOfClass:NSArray.class] ? d[@"queryCommands"] : defs[@"queryCommands"];
    NSMutableArray *allowedQueries = [NSMutableArray arrayWithObject:@"查询"];
    for (id query in queries) {
        if ([query isKindOfClass:NSString.class] && ![allowedQueries containsObject:query] &&
            !WXRecognizesAccountingCommand([self fullCommand:query], self)) [allowedQueries addObject:query];
    }
    self.queryCommands = allowedQueries;
    self.exportCommands      = [d[@"exportCommands"] isKindOfClass:[NSArray class]] ? d[@"exportCommands"] : defs[@"exportCommands"];
    NSString *rawAlias = [d[@"aliasCommand"] isKindOfClass:[NSString class]] ? [d[@"aliasCommand"] stringByTrimmingCharactersInSet:ws] : @"";
    self.aliasCommand        = rawAlias.length > 0 ? rawAlias : defs[@"aliasCommand"];
    NSString *rawSettings = [d[@"settingsCommand"] isKindOfClass:[NSString class]] ? [d[@"settingsCommand"] stringByTrimmingCharactersInSet:ws] : @"";
    self.settingsCommand     = rawSettings.length > 0 ? rawSettings : defs[@"settingsCommand"];
    self.quickNotes          = [d[@"quickNotes"] isKindOfClass:[NSArray class]] ? d[@"quickNotes"] : defs[@"quickNotes"];
    self.levels              = [d[@"levels"] isKindOfClass:[NSArray class]] ? d[@"levels"] : defs[@"levels"];
    self.customBlocks        = [d[@"customBlocks"] isKindOfClass:[NSArray class]] ? d[@"customBlocks"] : defs[@"customBlocks"];

    self.floatingBallEnabled = WXBoolValue(d[@"floatingBallEnabled"], [defs[@"floatingBallEnabled"] boolValue]);
    self.swallowCommand      = WXBoolValue(d[@"swallowCommand"],      [defs[@"swallowCommand"] boolValue]);
    self.interceptBeforeSend = WXBoolValue(d[@"interceptBeforeSend"], [defs[@"interceptBeforeSend"] boolValue]);
    self.inputReactive       = WXBoolValue(d[@"verifiedInputReactive"], [defs[@"verifiedInputReactive"] boolValue]);
    self.showReceipt         = WXBoolValue(d[@"showReceipt"],         [defs[@"showReceipt"] boolValue]);
    self.writeCSV            = WXBoolValue(d[@"writeCSV"],            [defs[@"writeCSV"] boolValue]);
    self.duplicateConfirm    = WXBoolValue(d[@"duplicateConfirm"],   [defs[@"duplicateConfirm"] boolValue]);
    self.duplicateWindowSeconds = WXIntegerValue(d[@"duplicateWindowSeconds"], [defs[@"duplicateWindowSeconds"] integerValue]);
    self.testMode            = WXBoolValue(d[@"testMode"],            [defs[@"testMode"] boolValue]);

    self.autoFillNotice      = WXBoolValue(d[@"autoFillNotice"],     [defs[@"autoFillNotice"] boolValue]);
    self.clearCommandInput   = WXBoolValue(d[@"clearCommandInput"],  [defs[@"clearCommandInput"] boolValue]);
    self.noticeTemplate      = d[@"noticeTemplate"]     ?: defs[@"noticeTemplate"];
    self.subNoticeTemplate   = d[@"subNoticeTemplate"]  ?: defs[@"subNoticeTemplate"];
    NSInteger oldMode = WXIntegerValue(d[@"salutationMode"], 0);
    NSUInteger oldOptions = oldMode == 2 ? WXNoticeSalutationRemark :
        (oldMode == 3 ? WXNoticeSalutationNickname : WXNoticeSalutationGender);
    NSUInteger savedOptions = WXIntegerValue(d[@"salutationOptions"], oldOptions) &
        (WXNoticeSalutationNickname | WXNoticeSalutationRemark | WXNoticeSalutationGender);
    self.salutationOptions = savedOptions ?: WXNoticeSalutationGender;
    self.salutationFallback  = d[@"salutationFallback"] ?: defs[@"salutationFallback"];
    self.showRankInNotice    = WXBoolValue(d[@"showRankInNotice"],   [defs[@"showRankInNotice"] boolValue]);
    self.noticeRankTitle    = [d[@"noticeRankTitle"] isKindOfClass:NSString.class] ? d[@"noticeRankTitle"] : kWXDefaultNoticeRankTitle;
    self.noticeFieldTitles  = [d[@"noticeFieldTitles"] isKindOfClass:NSDictionary.class] ? d[@"noticeFieldTitles"] : @{};
    self.showUpgradeReminder = WXBoolValue(d[@"showUpgradeReminder"],[defs[@"showUpgradeReminder"] boolValue]);
    self.showMemberLinkInNotice = WXBoolValue(d[@"showMemberLinkInNotice"], [defs[@"showMemberLinkInNotice"] boolValue]);
    NSString *rawLinkTpl = [d[@"memberLinkTemplate"] isKindOfClass:[NSString class]] ? d[@"memberLinkTemplate"] : @"";
    self.memberLinkTemplate = [rawLinkTpl stringByTrimmingCharactersInSet:ws].length > 0
        ? rawLinkTpl : defs[@"memberLinkTemplate"];

    self.repurchaseEnabled   = WXBoolValue(d[@"repurchaseEnabled"],  [defs[@"repurchaseEnabled"] boolValue]);
    self.repurchaseDays      = WXIntegerValue(d[@"repurchaseDays"],  [defs[@"repurchaseDays"] integerValue]);

    NSInteger fallbackSchema = hadSavedConfig ? 1 : [defs[@"schemaVersion"] integerValue];
    self.schemaVersion       = d[@"schemaVersion"] ? WXIntegerValue(d[@"schemaVersion"], fallbackSchema) : fallbackSchema;
    // 保护动作：以默认值为底，用已保存的值覆盖（兼容新增动作项）
    NSMutableDictionary *pa = [[self defaultProtectedActions] mutableCopy];
    NSDictionary *savedPA = d[@"protectedActions"];
    if ([savedPA isKindOfClass:[NSDictionary class]]) {
        for (NSString *k in pa.allKeys) {
            if (savedPA[k]) pa[k] = @([savedPA[k] boolValue]);
        }
    }
    self.protectedActions    = pa;
    self.customerTags        = d[@"customerTags"] ?: defs[@"customerTags"];

    self.noticeUseBlocks     = WXBoolValue(d[@"noticeUseBlocks"], [defs[@"noticeUseBlocks"] boolValue]);
    self.noticeBlocks        = d[@"noticeBlocks"]     ?: defs[@"noticeBlocks"];
    self.subNoticeBlocks     = d[@"subNoticeBlocks"]  ?: defs[@"subNoticeBlocks"];
    self.sectionOrder        = d[@"sectionOrder"]     ?: defs[@"sectionOrder"];

    // v0.8 模板库
    self.noticeTemplates     = d[@"noticeTemplates"]    ?: defs[@"noticeTemplates"];
    self.activeTemplateName  = d[@"activeTemplateName"] ?: defs[@"activeTemplateName"];
    NSInteger referralRate = [d[@"referralPointsPerPerson"] integerValue];
    self.referralPointsPerPerson = referralRate > 0 && referralRate <= 999999999 ? referralRate : 100;
    self.showReferralCountInNotice = WXBoolValue(d[@"showReferralCountInNotice"], NO);
    self.showFreightBalanceInNotice = WXBoolValue(d[@"showFreightBalanceInNotice"], NO);
    self.showFreightExpiryInNotice = WXBoolValue(d[@"showFreightExpiryInNotice"], NO);
    self.alwaysShowShippingBanner = WXBoolValue(d[@"alwaysShowShippingBanner"], YES);
    NSInteger syncMin = d[@"autoSyncIntervalMinutes"] ? [d[@"autoSyncIntervalMinutes"] integerValue] : 5;
    self.autoSyncIntervalMinutes = (syncMin >= 0 && syncMin <= 1440) ? syncMin : 5;
    NSInteger resyncHr = d[@"autoResyncIntervalHours"] ? [d[@"autoResyncIntervalHours"] integerValue] : 24;
    self.autoResyncIntervalHours = (resyncHr >= 0 && resyncHr <= 720) ? resyncHr : 24;
    self.topTierNotice = [d[@"topTierNotice"] isKindOfClass:[NSString class]] ? d[@"topTierNotice"] : @"";
    self.memberNoticeTemplates = [d[@"memberNoticeTemplates"] isKindOfClass:[NSDictionary class]]
        ? d[@"memberNoticeTemplates"] : @{};
    self.blockSpacing        = WXBoolValue(d[@"blockSpacing"], [defs[@"blockSpacing"] boolValue]);

    // v0.9 升级文案：老配置没有这两个键时用默认（?: 已覆盖）
    self.upgradeReminderTemplate = d[@"upgradeReminderTemplate"] ?: defs[@"upgradeReminderTemplate"];
    self.upgradeBenefitTemplate  = d[@"upgradeBenefitTemplate"]  ?: defs[@"upgradeBenefitTemplate"];

    NSUserDefaults *localDefaults = NSUserDefaults.standardUserDefaults;
    NSArray *levelsBackup = [self validatedLevels:[localDefaults arrayForKey:WXMemberLevelsBackupKey]];
    NSArray *defaultLevels = [self normalizedLevels:defs[@"levels"]];
    NSArray *savedLevels = [self validatedLevels:d[@"levels"]];
    NSArray *normalizedSavedLevels = [self normalizedLevels:savedLevels];
    BOOL restoredLevels = levelsBackup.count &&
        (!savedLevels.count || [normalizedSavedLevels isEqualToArray:defaultLevels]) &&
        ![[self normalizedLevels:levelsBackup] isEqualToArray:normalizedSavedLevels];
    if (restoredLevels) {
        self.levels = levelsBackup;
    } else if (savedLevels.count) {
        self.levels = savedLevels;
        if (![normalizedSavedLevels isEqualToArray:defaultLevels]) {
            [localDefaults setObject:savedLevels forKey:WXMemberLevelsBackupKey];
        }
    } else {
        self.levels = [d[@"levels"] isKindOfClass:NSArray.class] ? d[@"levels"] : defaultLevels;
    }
    [self normalizeLevels];
    [self normalizeCustomBlocks];
    [self normalizeNoticeBlocks];
    [self normalizeSectionOrder];
    NSLog(@"[WeChatPoints] settings loaded, levels=%lu custom=%lu schema=%ld",
          (unsigned long)self.levels.count, (unsigned long)self.customBlocks.count,
          (long)self.schemaVersion);

    // 一次性迁移（旧模板替换等）
    BOOL migrated = [self migrateIfNeeded];
    if (migrated || restoredLevels) [self save];
    [self.lock unlock];
}

#pragma mark - 升级迁移

- (BOOL)migrateIfNeeded {
    NSInteger v = self.schemaVersion;
    BOOL changed = NO;
    // v0.3 及更早：通知模板是旧版（"🎉 感谢惠顾" 那套），替换为 v0.4 定稿模板。
    // 判断依据：模板里若含旧特征串且不含新版占位符 {本次米数}，视为旧模板。
    if (v < 2) {
        NSString *oldA = self.noticeTemplate ?: @"";
        NSString *oldS = self.subNoticeTemplate ?: @"";
        BOOL looksOld = ([oldA rangeOfString:@"感谢惠顾"].location != NSNotFound ||
                         [oldA rangeOfString:@"🎉 感谢"].location != NSNotFound) &&
                        [oldA rangeOfString:@"{本次米数}"].location == NSNotFound;
        if (looksOld || oldA.length == 0) {
            self.noticeTemplate = kWXDefaultNoticeTemplate;
            changed = YES;
            NSLog(@"[WeChatPoints] migrated old notice template -> v0.4 default");
        }
        if ([oldS rangeOfString:@"{本次米数}"].location == NSNotFound && oldS.length > 0) {
            self.subNoticeTemplate = kWXDefaultSubNoticeTemplate;
            changed = YES;
        }
        self.schemaVersion = 2;
        changed = YES;
    }
    // v0.6：初始化文案块与板块顺序；把旧用户切到可排序的分块模式。
    if (v < 3) {
        if (self.noticeBlocks.count == 0) {
            self.noticeBlocks = kWXDefaultNoticeBlocks;
            changed = YES;
        }
        if (self.subNoticeBlocks.count == 0) {
            self.subNoticeBlocks = kWXDefaultSubNoticeBlocks;
            changed = YES;
        }
        if (self.sectionOrder.count == 0) {
            self.sectionOrder = kWXDefaultSectionOrder;
            changed = YES;
        }
        // 只要 noticeTemplate 还是我们认识的（默认/旧）模板，就切到分块模式，
        // 这样文案块排序立即生效。用户自定义的整段模板也会保留，关掉分块即可用回。
        self.noticeUseBlocks = YES;
        self.schemaVersion = 3;
        changed = YES;
        NSLog(@"[WeChatPoints] migrated to schema 3: notice blocks + section order initialized");
    }
    // v0.8：初始化模板库；把旧的 noticeTemplate/subNoticeTemplate 收进模板库作为"我的原模板"，
    // 这样升级后设置不会丢。blockSpacing 默认 NO（紧凑），解决客户收到多空行的问题。
    if (v < 4) {
        NSMutableArray *tpls = [NSMutableArray arrayWithArray:(self.noticeTemplates ?: @[])];
        if (tpls.count == 0) {
            [tpls addObjectsFromArray:kWXDefaultNoticeTemplates];
        }
        // 若用户改过整段模板，保留一份并直接启用它（关闭分块模式），
        // 解决"设置里改了但客户收到的还是不一样"——旧版分块模式一直盖着整段模板。
        NSString *customAdd = self.noticeTemplate ?: @"";
        BOOL hasCustom = customAdd.length > 0 && ![customAdd isEqualToString:kWXDefaultNoticeTemplate];
        if (hasCustom) {
            BOOL exists = NO;
            for (NSDictionary *t in tpls) if ([t[@"name"] isEqualToString:@"我的原模板"]) exists = YES;
            if (!exists) {
                [tpls addObject:@{ @"name":@"我的原模板",
                                   @"addText":customAdd,
                                   @"subText":(self.subNoticeTemplate ?: kWXDefaultSubNoticeTemplate) }];
            }
            self.activeTemplateName = @"我的原模板";
            self.noticeUseBlocks = NO;
        }
        self.noticeTemplates = tpls;
        if (self.activeTemplateName.length == 0) self.activeTemplateName = kWXDefaultActiveTemplateName;
        // blockSpacing 保持读取到的值（默认 NO），无需强制
        self.schemaVersion = 4;
        changed = YES;
        NSLog(@"[WeChatPoints] migrated to schema 4: template library (%lu templates)",
              (unsigned long)self.noticeTemplates.count);
    }
    if (self.schemaVersion < 5) {
        // v0.9：升级文案模板初始化（load 里已用默认值兜底，这里只是把版本推进并落盘）
        if (self.upgradeReminderTemplate.length == 0)
            self.upgradeReminderTemplate = kWXDefaultUpgradeReminderTemplate;
        if (self.upgradeBenefitTemplate.length == 0)
            self.upgradeBenefitTemplate = kWXDefaultUpgradeBenefitTemplate;
        self.schemaVersion = 5;
        changed = YES;
        NSLog(@"[WeChatPoints] migrated to schema 5: upgrade text templates");
    }
    if (self.schemaVersion < 6) {
        // v0.20.1：迁移到老板定稿的 5 段清爽下单文案与排名/推荐独立控制
        self.noticeTemplate = kWXDefaultNoticeTemplate;
        self.subNoticeTemplate = kWXDefaultSubNoticeTemplate;
        self.noticeBlocks = kWXDefaultNoticeBlocks;
        self.subNoticeBlocks = kWXDefaultSubNoticeBlocks;
        self.upgradeReminderTemplate = kWXDefaultUpgradeReminderTemplate;
        self.noticeRankTitle = kWXDefaultNoticeRankTitle;
        self.showRankInNotice = YES;
        self.showReferralCountInNotice = YES;
        self.alwaysShowShippingBanner = YES;
        if (self.autoSyncIntervalMinutes <= 0) self.autoSyncIntervalMinutes = 5;
        if (self.autoResyncIntervalHours <= 0) self.autoResyncIntervalHours = 24;
        self.schemaVersion = 6;
        changed = YES;
        NSLog(@"[WeChatPoints] migrated to schema 6: 5-paragraph boss notice template & auto-sync defaults");
    }
    if (self.schemaVersion < 7) {
        // v0.20.2：去掉客户通知首行称呼外侧的［ ］方括号
        NSString *(^stripBrackets)(NSString *) = ^NSString *(NSString *s) {
            if (![s isKindOfClass:[NSString class]] || !s.length) return s;
            NSString *r = [s stringByReplacingOccurrencesOfString:@"［{客户名}］" withString:@"{客户名}"];
            r = [r stringByReplacingOccurrencesOfString:@"［{称呼}］" withString:@"{称呼}"];
            return r;
        };
        self.noticeTemplate = stripBrackets(self.noticeTemplate);
        self.subNoticeTemplate = stripBrackets(self.subNoticeTemplate);
        NSArray *(^stripBlocks)(NSArray *) = ^NSArray *(NSArray *arr) {
            if (![arr isKindOfClass:[NSArray class]]) return arr;
            NSMutableArray *out = [NSMutableArray arrayWithCapacity:arr.count];
            for (id item in arr) {
                if ([item isKindOfClass:[NSDictionary class]] && [item[@"text"] isKindOfClass:[NSString class]]) {
                    NSMutableDictionary *m = [item mutableCopy];
                    m[@"text"] = stripBrackets(m[@"text"]);
                    [out addObject:m];
                } else {
                    [out addObject:item];
                }
            }
            return out;
        };
        self.noticeBlocks = stripBlocks(self.noticeBlocks);
        self.subNoticeBlocks = stripBlocks(self.subNoticeBlocks);
        self.schemaVersion = 7;
        changed = YES;
        NSLog(@"[WeChatPoints] migrated to schema 7: stripped fullwidth brackets around salutation");
    }
    if (self.schemaVersion < 8) {
        // v0.21.4 R3：客户通知里的排名、推荐、运费补贴、截止日期统一默认关闭（之后手动开启会持久保存）
        self.showRankInNotice = NO;
        self.showReferralCountInNotice = NO;
        self.showFreightBalanceInNotice = NO;
        self.showFreightExpiryInNotice = NO;
        self.schemaVersion = 8;
        changed = YES;
        NSLog(@"[WeChatPoints] migrated to schema 8: default off rank/referral/freight/expiry in notice");
    }
    return changed;
}

- (void)restoreDefaultTemplates {
    NSMutableDictionary *custom = [self.memberNoticeTemplates mutableCopy];
    [custom removeObjectForKey:WXMemberPurchaseKind];
    self.memberNoticeTemplates = custom ?: @{};
    self.noticeTemplate = kWXDefaultNoticeTemplate;
    self.subNoticeTemplate = kWXDefaultSubNoticeTemplate;
    self.noticeBlocks = kWXDefaultNoticeBlocks;
    self.subNoticeBlocks = kWXDefaultSubNoticeBlocks;
    self.noticeUseBlocks = YES;
    self.noticeTemplates = kWXDefaultNoticeTemplates;
    self.activeTemplateName = kWXDefaultActiveTemplateName;
    [self save];
}

- (BOOL)applyTemplateNamed:(NSString *)name {
    if (name.length == 0) return NO;
    for (NSDictionary *t in self.noticeTemplates) {
        if ([t[@"name"] isEqualToString:name]) {
            NSString *previousAdd = self.noticeTemplate, *previousSub = self.subNoticeTemplate;
            NSString *previousName = self.activeTemplateName;
            NSDictionary *previousCustom = self.memberNoticeTemplates;
            BOOL previousBlocks = self.noticeUseBlocks;
            NSString *add = t[@"addText"];
            NSString *sub = t[@"subText"];
            if (add.length > 0) {
                NSMutableDictionary *custom = [self.memberNoticeTemplates mutableCopy];
                [custom removeObjectForKey:WXMemberPurchaseKind];
                self.memberNoticeTemplates = custom ?: @{};
                self.noticeTemplate = add;
            }
            if (sub.length > 0) self.subNoticeTemplate = sub;
            self.activeTemplateName = name;
            // 模板库用整段模板渲染，关闭分块模式，确保"设置里长啥样客户就收到啥样"
            self.noticeUseBlocks = NO;
            if ([self save]) return YES;
            self.noticeTemplate = previousAdd;
            self.subNoticeTemplate = previousSub;
            self.activeTemplateName = previousName;
            self.memberNoticeTemplates = previousCustom;
            self.noticeUseBlocks = previousBlocks;
            return NO;
        }
    }
    return NO;
}

- (BOOL)updatePurchasePresetNamed:(NSString *)name text:(NSString *)text {
    if (!name.length || ![text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length)
        return NO;
    NSArray *previousTemplates = self.noticeTemplates;
    NSUInteger index = [previousTemplates indexOfObjectPassingTest:^BOOL(NSDictionary *preset, NSUInteger i, BOOL *stop) {
        return [preset[@"name"] isEqualToString:name];
    }];
    if (!previousTemplates.count || index == NSNotFound) return NO;

    NSMutableDictionary *preset = [previousTemplates[index] mutableCopy];
    preset[@"addText"] = text;
    NSMutableArray *templates = [previousTemplates mutableCopy];
    templates[index] = preset;
    NSString *previousText = self.noticeTemplate;
    NSDictionary *previousCustom = self.memberNoticeTemplates;
    BOOL previousBlocks = self.noticeUseBlocks;
    self.noticeTemplates = templates;
    if ([self.activeTemplateName isEqualToString:name]) {
        NSMutableDictionary *custom = [previousCustom mutableCopy];
        [custom removeObjectForKey:WXMemberPurchaseKind];
        self.memberNoticeTemplates = custom ?: @{};
        self.noticeTemplate = text;
        self.noticeUseBlocks = NO;
    }
    if ([self save]) return YES;
    self.noticeTemplates = previousTemplates;
    self.noticeTemplate = previousText;
    self.memberNoticeTemplates = previousCustom;
    self.noticeUseBlocks = previousBlocks;
    return NO;
}

- (BOOL)isActionProtected:(NSString *)actionKey {
    if (actionKey.length == 0) return NO;
    [self.lock lock];
    NSNumber *v = self.protectedActions[actionKey];
    [self.lock unlock];
    if (!v) {
        // 未在字典里 -> 查默认表
        for (NSDictionary *a in kWXProtectedActions) {
            if ([a[@"key"] isEqualToString:actionKey]) return [a[@"def"] boolValue];
        }
        return NO;
    }
    return [v boolValue];
}

- (BOOL)save {
    if (WXMemberRecoveryBlocked()) return NO;
    [self.lock lock];
    NSCharacterSet *ws = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    NSString *safePrefix = [self.prefix stringByTrimmingCharactersInSet:ws];
    NSString *safeAlias = [self.aliasCommand stringByTrimmingCharactersInSet:ws];
    NSString *safeSettings = [self.settingsCommand stringByTrimmingCharactersInSet:ws];
    if (!safePrefix.length) { safePrefix = kWXRecordPrefix; self.prefix = safePrefix; }
    if (!safeAlias.length) { safeAlias = kWXAliasCommand; self.aliasCommand = safeAlias; }
    if (!safeSettings.length) { safeSettings = kWXSettingsCommand; self.settingsCommand = safeSettings; }
    NSDictionary *d = @{
        @"prefix":              safePrefix,
        @"addKeywords":         self.addKeywords ?: @[],
        @"subKeywords":         self.subKeywords ?: @[],
        @"queryCommands":       self.queryCommands ?: @[],
        @"exportCommands":      self.exportCommands ?: @[],
        @"aliasCommand":        safeAlias,
        @"settingsCommand":     safeSettings,
        @"quickNotes":          self.quickNotes ?: @[],
        @"levels":              self.levels ?: @[],
        @"floatingBallEnabled": @(self.floatingBallEnabled),
        @"swallowCommand":      @(self.swallowCommand),
        @"interceptBeforeSend": @(self.interceptBeforeSend),
        @"verifiedInputReactive": @(self.inputReactive),
        @"showReceipt":         @(self.showReceipt),
        @"writeCSV":            @(self.writeCSV),
        @"duplicateConfirm":    @(self.duplicateConfirm),
        @"duplicateWindowSeconds": @(self.duplicateWindowSeconds),
        @"testMode":            @(self.testMode),
        @"autoFillNotice":      @(self.autoFillNotice),
        @"clearCommandInput":   @(self.clearCommandInput),
        @"noticeTemplate":      self.noticeTemplate ?: kWXDefaultNoticeTemplate,
        @"subNoticeTemplate":   self.subNoticeTemplate ?: kWXDefaultSubNoticeTemplate,
        @"salutationOptions":   @(self.salutationOptions),
        @"salutationMode":      @((self.salutationOptions & WXNoticeSalutationRemark) ? 2 :
                                  ((self.salutationOptions & WXNoticeSalutationNickname) ? 3 : 0)),
        @"salutationFallback":  self.salutationFallback ?: kWXDefaultSalutationFallback,
        @"showRankInNotice":    @(self.showRankInNotice),
        @"noticeRankTitle":     self.noticeRankTitle.length ? self.noticeRankTitle : kWXDefaultNoticeRankTitle,
        @"noticeFieldTitles":   self.noticeFieldTitles ?: @{},
        @"showUpgradeReminder": @(self.showUpgradeReminder),
        @"showMemberLinkInNotice": @(self.showMemberLinkInNotice),
        @"memberLinkTemplate":  self.memberLinkTemplate.length ? self.memberLinkTemplate : kWXDefaultMemberLinkTemplate,
        @"customBlocks":        self.customBlocks ?: @[],
        @"repurchaseEnabled":   @(self.repurchaseEnabled),
        @"repurchaseDays":      @(self.repurchaseDays),
        @"schemaVersion":       @(self.schemaVersion),
        @"protectedActions":    self.protectedActions ?: @{},
        @"customerTags":        self.customerTags ?: @[],
        @"noticeUseBlocks":     @(self.noticeUseBlocks),
        @"noticeBlocks":        self.noticeBlocks ?: @[],
        @"subNoticeBlocks":     self.subNoticeBlocks ?: @[],
        @"sectionOrder":        self.sectionOrder ?: @[],
        @"noticeTemplates":     self.noticeTemplates ?: @[],
        @"activeTemplateName":  self.activeTemplateName ?: @"",
        @"memberNoticeTemplates":self.memberNoticeTemplates ?: @{},
        @"referralPointsPerPerson":@(self.referralPointsPerPerson),
        @"showReferralCountInNotice":@(self.showReferralCountInNotice),
        @"showFreightBalanceInNotice":@(self.showFreightBalanceInNotice),
        @"showFreightExpiryInNotice":@(self.showFreightExpiryInNotice),
        @"alwaysShowShippingBanner":@(self.alwaysShowShippingBanner),
        @"autoSyncIntervalMinutes":@(self.autoSyncIntervalMinutes),
        @"autoResyncIntervalHours":@(self.autoResyncIntervalHours),
        @"topTierNotice":self.topTierNotice ?: @"",
        @"blockSpacing":        @(self.blockSpacing),
        @"upgradeReminderTemplate": self.upgradeReminderTemplate ?: kWXDefaultUpgradeReminderTemplate,
        @"upgradeBenefitTemplate":  self.upgradeBenefitTemplate  ?: kWXDefaultUpgradeBenefitTemplate
    };
    BOOL ok = [d writeToFile:[self settingsPath] atomically:YES];
    [self.lock unlock];
    return ok;
}

- (NSArray<NSDictionary *> *)validatedLevels:(id)levels {
    if (![levels isKindOfClass:NSArray.class] || ![levels count]) return nil;
    NSMutableArray<NSDictionary *> *validated = [NSMutableArray arrayWithCapacity:[levels count]];
    for (id item in levels) {
        if (![item isKindOfClass:[NSDictionary class]]) return nil;
        NSDictionary *lvl = item;
        id rawMin = lvl[@"min"];
        if (![rawMin respondsToSelector:@selector(integerValue)]) return nil;
        NSInteger minVal = [rawMin integerValue];
        if (minVal < 0) return nil;
        NSString *name = [lvl[@"name"] isKindOfClass:[NSString class]] ? lvl[@"name"] : @"";
        if (!name.length) return nil;
        NSMutableDictionary *clean = [lvl mutableCopy];
        clean[@"min"] = @(minVal);
        [validated addObject:[clean copy]];
    }
    NSArray *sorted = [validated sortedArrayUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [a[@"min"] compare:b[@"min"]];
    }];
    if ([sorted.firstObject[@"min"] integerValue] != 0) return nil;
    NSMutableSet *thresholds = [NSMutableSet set];
    for (NSDictionary *level in sorted) {
        if ([thresholds containsObject:level[@"min"]]) return nil;
        [thresholds addObject:level[@"min"]];
    }
    return sorted;
}

- (BOOL)saveMemberLevels:(NSArray<NSDictionary *> *)levels {
    NSArray *sorted = [self validatedLevels:levels];
    if (!sorted) return NO;
    [self.lock lock];
    NSArray *previous = self.levels;
    self.levels = [self normalizedLevels:sorted];
    if ([self save]) {
        [NSUserDefaults.standardUserDefaults setObject:self.levels forKey:WXMemberLevelsBackupKey];
        [self.lock unlock];
        [WXRepurchaseEngine invalidate];
        [[NSNotificationCenter defaultCenter] postNotificationName:@"WXMemberLevelsDidChange" object:nil];
        return YES;
    }
    self.levels = previous;
    [self.lock unlock];
    return NO;
}

- (NSString *)memberNoticeTemplateForKind:(NSString *)kind {
    NSString *custom = self.memberNoticeTemplates[kind];
    if (custom.length) return custom;
    return @{
        WXMemberPurchaseKind:@"您好，本次拿货 {本次米数} 米，增加 {本次积分} 积分。当前积分余额 {当前积分}，会员等级 {等级}。\n{升级提醒}\n{升级福利}",
        WXMemberCreditKind:@"{称呼}，本次增加 {本次积分} 积分，已到账。\n当前积分：{当前积分}\n会员等级：{等级}",
        WXMemberReferralKind:@"[庆祝][庆祝]{称呼}，感谢您的信任和口口相传！\n本次推荐：{本次推荐人数} 人\n获得奖励：{本次推荐积分} 积分（已到账）\n当前积分：{当前积分}\n会员等级：{等级}\n每一份推荐都是对我们的认可，感谢您一直以来的支持！[握手]",
        WXMemberDebitKind:@"您好，本次扣减 {本次积分} 积分。当前积分余额 {当前积分}。",
        WXMemberReturnKind:@"{称呼}，已登记退货 {本次米数} 米，扣减 {本次积分} 积分。当前积分余额 {当前积分}。\n当前会员等级：{等级}\n{退货等级变化}",
        WXMemberRedemptionKind:@"{称呼}，本次兑换扣减 {本次积分} 积分。当前积分余额 {当前积分}。\n当前会员等级：{等级}"
    }[kind];
}

+ (NSString *)refreshedPurchaseNoticeTemplate {
    return @"{客户名}\n本次拿货已登记 ✅\n\n"
        @"本次登记：{本次米数} 米（已到账）\n可用积分：{当前积分} 分\n\n"
        @"会员等级：{等级}\n享受福利：{等级福利}\n{升级提醒}\n会员商城：{专属短链}\n\n"
        @"{排名行}\n伙伴推荐：{累计推荐人数} 人 [握手]\n"
        @"运费补贴：{运费补贴余额} 元\n有效期限：{运费有效期限}\n\n"
        @"感谢支持，有事随时喊我~";
}

static NSString *WXNoticeExpiryDay(NSDate *exclusiveEnd) {
    if (!exclusiveEnd) return nil;
    return [WXRepCommon dayKey:[exclusiveEnd dateByAddingTimeInterval:-1]];
}

static NSString *WXNoticeCalendarDate(NSDate *exclusiveEnd) {
    NSString *day = WXNoticeExpiryDay(exclusiveEnd);
    if (day.length != 8) return nil;
    return [NSString stringWithFormat:@"%@-%@-%@", [day substringToIndex:4],
        [day substringWithRange:NSMakeRange(4, 2)], [day substringFromIndex:6]];
}

- (NSString *)freightNoticeForEntry:(NSDictionary *)entry customer:(NSString *)customer {
    NSString *kind = entry[@"kind"];
    if (![kind isEqualToString:@"grant"] && ![kind isEqualToString:@"debit"] && ![kind isEqualToString:@"restore"]) return nil;
    NSString *name = [WXContactHelper salutationForWxid:customer options:self.salutationOptions fallback:self.salutationFallback];
    NSString *amount = [WXFreightStore amountFromCents:[entry[@"cents"] integerValue]];
    NSString *balance = [WXFreightStore amountFromCents:[entry[@"after"] integerValue]];
    if ([kind isEqualToString:@"debit"]) {
        return [NSString stringWithFormat:@"%@\n\n您的运费补贴已使用 ✅\n\n本次抵扣：%@ 元\n运费余额：%@ 元\n\n感谢支持，有事随时喊我~",
            name, amount, balance];
    }
    NSString *expiry = WXNoticeCalendarDate(entry[@"expiresAt"]) ?: @"永久有效";
    return [NSString stringWithFormat:@"%@\n\n您的运费补贴已到账 ✅\n\n本次补贴：%@ 元\n运费余额：%@ 元\n有效期限：%@\n\n感谢支持，有事随时喊我~",
        name, amount, balance, expiry];
}

- (NSString *)purchaseNoticeTemplate {
    NSString *text = self.memberNoticeTemplates[WXMemberPurchaseKind];
    if (!text.length && self.noticeUseBlocks) {
        NSMutableArray *blocks = [NSMutableArray array];
        for (NSDictionary *block in self.noticeBlocks) {
            if ([block[@"key"] isEqualToString:@"rank"]) {
                NSMutableDictionary *rank = [block mutableCopy];
                rank[@"enabled"] = @YES;
                [blocks addObject:rank];
            } else {
                [blocks addObject:block];
            }
        }
        text = WXNoticeBlocksToTemplate(blocks, self.blockSpacing);
    }
    if (!text.length) text = self.noticeTemplate.length ? self.noticeTemplate : kWXDefaultNoticeTemplate;
    NSMutableArray *lines = [[text componentsSeparatedByString:@"\n"] mutableCopy];
    NSUInteger after = [lines indexOfObjectPassingTest:^BOOL(NSString *line, NSUInteger index, BOOL *stop) {
        return [line containsString:@"{等级福利}"];
    }];
    if (after == NSNotFound) after = [lines indexOfObjectPassingTest:^BOOL(NSString *line, NSUInteger index, BOOL *stop) {
        return [line containsString:@"{当前积分}"];
    }];
    if (![text containsString:@"{排名行}"] && ![text containsString:@"{排名}"])
        [lines insertObject:@"{排名行}" atIndex:after == NSNotFound ? lines.count : after + 1];
    if (![text containsString:@"{累计推荐人数}"]) {
        NSUInteger position = [lines indexOfObjectPassingTest:^BOOL(NSString *line, NSUInteger index, BOOL *stop) {
            return [line containsString:@"{排名行}"] || [line containsString:@"{排名}"];
        }];
        [lines insertObject:@"伙伴推荐：{累计推荐人数} 人 [握手]" atIndex:position == NSNotFound ? lines.count : position + 1];
    }
    return [lines componentsJoinedByString:@"\n"];
}

- (BOOL)savePurchaseNoticeTemplate:(NSString *)text {
    if (![text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length) return NO;
    NSDictionary *previous = self.memberNoticeTemplates;
    NSMutableDictionary *custom = [previous mutableCopy] ?: [NSMutableDictionary dictionary];
    custom[WXMemberPurchaseKind] = text;
    self.memberNoticeTemplates = custom;
    if ([self save]) return YES;
    self.memberNoticeTemplates = previous;
    return NO;
}

- (NSString *)previewSalutation {
    NSString *name = (self.salutationOptions & WXNoticeSalutationRemark) ? @"陈客户" :
        ((self.salutationOptions & WXNoticeSalutationNickname) ? @"小陈" : @"");
    if (self.salutationOptions & WXNoticeSalutationGender) return [name stringByAppendingString:@"老板"];
    return name.length ? name : @"老板";
}

static NSString *WXReplaceNoticeTokens(NSString *text, NSDictionary<NSString *, NSString *> *values) {
    if (!text.length || !values.count) return text ?: @"";
    static NSRegularExpression *tokenRegex = nil;
    static dispatch_once_t tokenOnce;
    dispatch_once(&tokenOnce, ^{
        tokenRegex = [NSRegularExpression regularExpressionWithPattern:@"\\{[^}]+\\}" options:0 error:nil];
    });
    NSArray<NSTextCheckingResult *> *matches = [tokenRegex matchesInString:text options:0 range:NSMakeRange(0, text.length)];
    if (!matches.count) return text;
    NSMutableString *buf = [text mutableCopy];
    for (NSTextCheckingResult *m in [matches reverseObjectEnumerator]) {
        NSString *key = [text substringWithRange:m.range];
        NSString *val = values[key];
        if (val) [buf replaceCharactersInRange:m.range withString:val];
    }
    return buf;
}

- (NSString *)memberNoticeForKind:(NSString *)kind customer:(NSString *)customer
                           delta:(NSInteger)delta meters:(NSInteger)meters preview:(BOOL)preview {
    NSUInteger count = [kind isEqualToString:WXMemberReferralKind] && !customer.length ? 1 : 0;
    return [self memberNoticeForKind:kind customer:customer delta:count ? self.referralPointsPerPerson : delta
        meters:meters preview:preview referralCount:count referralRate:count ? self.referralPointsPerPerson : 0];
}

- (NSString *)memberNoticeForKind:(NSString *)kind customer:(NSString *)customer
                           delta:(NSInteger)delta meters:(NSInteger)meters preview:(BOOL)preview
                    referralCount:(NSUInteger)referralCount referralRate:(NSUInteger)referralRate {
    return [self memberNoticeForKind:kind customer:customer delta:delta meters:meters preview:preview
        referralCount:referralCount referralRate:referralRate templateText:nil];
}

- (NSString *)previewMemberNoticeForKind:(NSString *)kind templateText:(NSString *)text {
    BOOL referral = [kind isEqualToString:WXMemberReferralKind];
    BOOL actualReturn = [kind isEqualToString:WXMemberReturnKind];
    BOOL debit = actualReturn || [kind isEqualToString:WXMemberRedemptionKind];
    NSInteger delta = referral ? self.referralPointsPerPerson : (debit ? -100 : 100);
    return [self memberNoticeForKind:kind customer:nil delta:delta meters:actualReturn ? -100 : 0
        preview:YES referralCount:referral ? 1 : 0 referralRate:referral ? self.referralPointsPerPerson : 0
        templateText:text];
}

- (NSString *)memberNoticeForKind:(NSString *)kind customer:(NSString *)customer
                           delta:(NSInteger)delta meters:(NSInteger)meters preview:(BOOL)preview
                    referralCount:(NSUInteger)referralCount referralRate:(NSUInteger)referralRate
                    templateText:(NSString *)text {
    if ([kind isEqualToString:WXMemberPurchaseKind]) {
        if (!customer.length) return [self previewPurchaseNoticeTemplate:text];
        return preview ? [self previewNoticeForWxid:customer delta:delta meters:meters note:@"" isAdd:YES]
                       : [self renderNoticeForWxid:customer delta:delta meters:meters note:@"" isAdd:YES];
    }
    WXPointsStore *store = [WXPointsStore sharedStore];
    NSInteger points = customer.length ? [store pointsForWxid:customer] + (preview ? delta : 0) : (referralCount ? 400 + delta : 380);
    NSInteger totalMeters = customer.length ? [store metersForWxid:customer] + (preview ? meters : 0) : 500;
    NSString *tier = [self levelForMeters:totalMeters][@"name"] ?: @"普通会员";
    BOOL returnOrRedemption = [kind isEqualToString:WXMemberReturnKind] || [kind isEqualToString:WXMemberRedemptionKind];
    NSString *name = customer.length ? [WXContactHelper salutationForWxid:customer
        options:self.salutationOptions fallback:self.salutationFallback] : [self previewSalutation];
    NSMutableString *message = [(text ?: [self memberNoticeTemplateForKind:kind]) mutableCopy];
    if (returnOrRedemption) {
        if (![message containsString:@"{称呼}"] && ![message containsString:@"{客户名}"]) {
            if ([message hasPrefix:@"您好"]) [message replaceCharactersInRange:NSMakeRange(0, 2) withString:@"{称呼}"];
            else [message insertString:@"{称呼}，" atIndex:0];
        }
        if (![message containsString:@"{等级}"] && ![message containsString:@"{当前等级}"])
            [message appendString:@"\n当前会员等级：{等级}"];
    }
    NSMutableDictionary *variables = [@{@"{客户名}":name ?: @"客户", @"{称呼}":name ?: @"客户",
        @"{等级}":tier, @"{当前等级}":tier,
        @"{本次积分}":@(labs(delta)).stringValue, @"{本次米数}":@(labs(meters)).stringValue, @"{当前积分}":@(points).stringValue,
        @"{累计米数}":@(totalMeters).stringValue} mutableCopy];
    NSUInteger accumulated = customer.length ? [store referralCountForWxid:customer] + (preview ? referralCount : 0) : 3;
    [variables addEntriesFromDictionary:@{@"{本次推荐人数}":@(referralCount).stringValue,
        @"{每人推荐积分}":@(referralRate).stringValue, @"{本次推荐积分}":@(referralCount * referralRate).stringValue,
        @"{累计推荐人数}":self.showReferralCountInNotice ? @(accumulated).stringValue : @""}];
    [variables addEntriesFromDictionary:[self upgradeNoticeVariablesForMeters:totalMeters]];
    NSString *previousTier = [self levelForMeters:totalMeters - meters][@"name"] ?: @"普通会员";
    variables[@"{退货等级变化}"] = [kind isEqualToString:WXMemberReturnKind] && ![previousTier isEqualToString:tier]
        ? [NSString stringWithFormat:@"会员等级已调整为%@。", tier] : @"";
    {
        NSArray *lines = [message componentsSeparatedByString:@"\n"];
        NSMutableArray *titled = [NSMutableArray arrayWithCapacity:lines.count];
        for (NSString *line in lines) {
            if ((!self.showReferralCountInNotice && [line containsString:@"{累计推荐人数}"]) ||
                (!self.showUpgradeReminder && ([line containsString:@"{升级提醒}"] || [line containsString:@"{升级福利}"]))) continue;
            [titled addObject:WXNoticeLineWithCustomTitle(line, variables, self.noticeFieldTitles)];
        }
        message = [[titled componentsJoinedByString:@"\n"] mutableCopy];
    }
    return [WXReplaceNoticeTokens(message, variables) stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

- (NSDictionary<NSString *, NSString *> *)upgradeNoticeVariablesForMeters:(NSInteger)meters {
    if (!self.showUpgradeReminder) return @{@"{升级提醒}":@"", @"{升级福利}":@""};
    NSDictionary *next = [self nextLevelForMeters:meters];
    if (!next) return @{@"{升级提醒}":self.topTierNotice.length ? self.topTierNotice : @"您已是最高等级会员，感谢一直以来的支持！", @"{升级福利}":@""};
    NSString *benefit = [next[@"upgradeBenefit"] length] ? next[@"upgradeBenefit"] : (next[@"benefit"] ?: @"");
    NSDictionary *values = @{
        @"{差额米数}":@([next[@"min"] integerValue] - meters).stringValue,
        @"{下一等级}":next[@"name"] ?: @"下一等级", @"{下一等级福利}":benefit,
        @"{当前等级}":[self levelForMeters:meters][@"name"] ?: @"—", @"{当前米数}":@(meters).stringValue
    };
    NSString *reminder = self.upgradeReminderTemplate.length ? self.upgradeReminderTemplate : kWXDefaultUpgradeReminderTemplate;
    NSString *text = benefit.length ? (self.upgradeBenefitTemplate.length ? self.upgradeBenefitTemplate : kWXDefaultUpgradeBenefitTemplate) : @"";
    if (self.noticeFieldTitles.count) {
        NSMutableArray *copy = [NSMutableArray array];
        for (NSString *template in @[reminder, text]) {
            NSMutableArray *lines = [NSMutableArray array];
            for (NSString *line in [template componentsSeparatedByString:@"\n"])
                [lines addObject:WXNoticeLineWithCustomTitle(line, values, self.noticeFieldTitles)];
            [copy addObject:[lines componentsJoinedByString:@"\n"]];
        }
        reminder = copy[0];
        text = copy[1];
    }
    reminder = WXReplaceNoticeTokens(reminder, values);
    text = WXReplaceNoticeTokens(text, values);
    return @{@"{升级提醒}":reminder, @"{升级福利}":text};
}

- (void)resetDefaults {
    [self.lock lock];
    [NSUserDefaults.standardUserDefaults removeObjectForKey:WXMemberLevelsBackupKey];
    [[NSFileManager defaultManager] removeItemAtPath:[self settingsPath] error:nil];
    [self load];
    [self save];
    [self.lock unlock];
}

- (void)normalizeLevels {
    NSArray *normalized = [self normalizedLevels:self.levels];
    self.levels = normalized.count ? normalized : [self normalizedLevels:kWXDefaultLevels];
}

- (NSArray *)normalizedLevels:(NSArray *)levels {
    NSMutableArray *arr = [NSMutableArray array];
    for (id obj in levels) {
        if (![obj isKindOfClass:[NSDictionary class]]) continue;
        NSDictionary *d = obj;
        id rawMin = d[@"min"];
        NSString *name = [d[@"name"] isKindOfClass:[NSString class]] ? d[@"name"] : nil;
        NSString *benefit = [d[@"benefit"] isKindOfClass:[NSString class]] ? d[@"benefit"] : nil;
        NSString *upgradeBenefit = [d[@"upgradeBenefit"] isKindOfClass:[NSString class]] ? d[@"upgradeBenefit"] : nil;
        if (![rawMin respondsToSelector:@selector(integerValue)] || !name.length) continue;
        NSNumber *min = @([rawMin integerValue]);
        [arr addObject:@{ @"min":min, @"name":name,
                          @"benefit":benefit ?: @"",
                          @"upgradeBenefit":upgradeBenefit ?: @"",
                          @"monthlyBenefit":[d[@"monthlyBenefit"] isKindOfClass:[NSString class]] ? d[@"monthlyBenefit"] : @"" }];
    }
    [arr sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [a[@"min"] compare:b[@"min"]];
    }];
    return arr;
}

- (void)normalizeCustomBlocks {
    NSMutableArray *arr = [NSMutableArray array];
    for (id obj in self.customBlocks) {
        if (![obj isKindOfClass:[NSDictionary class]]) continue;
        NSDictionary *d = obj;
        NSString *title = d[@"title"];
        NSString *content = d[@"content"];
        if (title.length == 0 && content.length == 0) continue;
        [arr addObject:@{ @"title":title ?: @"", @"content":content ?: @"",
                          @"enabled":@(d[@"enabled"] ? [d[@"enabled"] boolValue] : YES) }];
    }
    self.customBlocks = arr;
}

- (void)normalizeNoticeBlocks {
    self.noticeBlocks = [self sanitizeBlockArray:self.noticeBlocks
                                          fallback:kWXDefaultNoticeBlocks];
    self.subNoticeBlocks = [self sanitizeBlockArray:self.subNoticeBlocks
                                            fallback:kWXDefaultSubNoticeBlocks];
}

- (NSArray *)sanitizeBlockArray:(NSArray *)input fallback:(NSArray *)fallback {
    NSMutableArray *arr = [NSMutableArray array];
    for (id obj in input) {
        if (![obj isKindOfClass:[NSDictionary class]]) continue;
        NSDictionary *d = obj;
        NSString *key = d[@"key"];
        NSString *text = d[@"text"];
        if (key.length == 0) continue;
        [arr addObject:@{ @"key":key,
                          @"text":text ?: @"",
                          @"enabled":@(d[@"enabled"] ? [d[@"enabled"] boolValue] : YES) }];
    }
    return arr.count > 0 ? arr : fallback;
}

- (void)normalizeSectionOrder {
    NSArray *valid = kWXDefaultSectionOrder;
    NSMutableArray *arr = [NSMutableArray array];
    for (NSString *s in self.sectionOrder) {
        if ([valid containsObject:s] && ![arr containsObject:s]) [arr addObject:s];
    }
    // 补齐默认顺序里新增但用户排序里没有的板块
    for (NSString *s in valid) if (![arr containsObject:s]) [arr addObject:s];
    self.sectionOrder = arr;
}

- (void)restoreDefaultNoticeBlocks {
    self.noticeBlocks = kWXDefaultNoticeBlocks;
    self.subNoticeBlocks = kWXDefaultSubNoticeBlocks;
    [self save];
}

- (void)restoreDefaultSectionOrder {
    self.sectionOrder = kWXDefaultSectionOrder;
    [self save];
}

#pragma mark - 查询

- (NSDictionary *)levelForMeters:(NSInteger)meters {
    [self.lock lock];
    NSArray<NSDictionary *> *lvls = [self.levels copy];
    [self.lock unlock];
    NSDictionary *hit = nil;
    for (NSDictionary *lv in lvls) {
        if (meters >= [lv[@"min"] integerValue]) hit = lv; else break;
    }
    return hit;
}

- (NSDictionary *)levelForPoints:(NSInteger)points {
    return [self levelForMeters:points];   // 1 米 = 1 积分
}

- (NSDictionary *)nextLevelForMeters:(NSInteger)meters {
    [self.lock lock];
    NSArray<NSDictionary *> *lvls = [self.levels copy];
    [self.lock unlock];
    for (NSDictionary *lv in lvls) {
        if ([lv[@"min"] integerValue] > meters) return lv;
    }
    return nil;
}

- (NSString *)fullCommand:(NSString *)cmd {
    [self.lock lock];
    NSString *p = self.prefix;
    [self.lock unlock];
    return [NSString stringWithFormat:@"%@%@", p.length ? p : @"#", cmd ?: @""];
}

#pragma mark - 客户通知渲染

+ (NSArray<NSString *> *)noticeFieldTitleTokens {
    return @[@"{客户名}", @"{称呼}", @"{本次米数}", @"{本次积分}", @"{累计米数}",
        @"{当前积分}", @"{等级}", @"{当前等级}", @"{等级福利}", @"{排名}", @"{升级提醒}", @"{升级福利}",
        @"{自定义内容}", @"{备注}", @"{退货等级变化}", @"{差额米数}", @"{下一等级}", @"{下一等级福利}", @"{当前米数}",
        @"{本次推荐人数}", @"{累计推荐人数}", @"{每人推荐积分}", @"{本次推荐积分}"];
}

static NSString *WXNoticeLineWithTitle(NSString *line, NSUInteger fieldStart, NSString *title) {
    NSString *before = [line substringToIndex:fieldStart];
    NSRange colon = [before rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"：:"]
                                            options:NSBackwardsSearch];
    NSCharacterSet *whitespace = NSCharacterSet.whitespaceCharacterSet;
    if (colon.location != NSNotFound &&
        ![[before substringFromIndex:NSMaxRange(colon)] stringByTrimmingCharactersInSet:whitespace].length) {
        NSCharacterSet *segmentStop = [NSCharacterSet characterSetWithCharactersInString:@"}，,；;｜|/"];
        NSRange prevSep = [before rangeOfCharacterFromSet:segmentStop options:NSBackwardsSearch
                                                    range:NSMakeRange(0, colon.location)];
        NSUInteger searchStart = prevSep.location == NSNotFound ? 0 : NSMaxRange(prevSep);
        NSRange headingRange = [before rangeOfCharacterFromSet:whitespace.invertedSet options:0
                                                         range:NSMakeRange(searchStart, colon.location - searchStart)];
        if (headingRange.location != NSNotFound) {
            return [line stringByReplacingCharactersInRange:NSMakeRange(headingRange.location, colon.location - headingRange.location)
                withString:title];
        }
    }
    return [line stringByReplacingCharactersInRange:NSMakeRange(fieldStart, 0)
        withString:[title stringByAppendingString:@"："]];
}

static NSString *WXNoticeLineWithCustomTitle(NSString *line, NSDictionary *values, NSDictionary *titles) {
    if (!line.length || !titles.count) return line;
    NSString *out = line;
    NSUInteger pos = 0;
    while (pos < out.length) {
        NSRange field = [out rangeOfString:@"{" options:0 range:NSMakeRange(pos, out.length - pos)];
        if (field.location == NSNotFound) break;
        NSRange close = [out rangeOfString:@"}" options:0 range:NSMakeRange(field.location, out.length - field.location)];
        if (close.location == NSNotFound) break;
        NSString *token = [out substringWithRange:NSMakeRange(field.location, NSMaxRange(close) - field.location)];
        NSString *title = titles[token], *value = values[token];
        if (![title isKindOfClass:NSString.class] || !title.length ||
            ![value isKindOfClass:NSString.class] || !value.length) {
            pos = field.location + 1;
            continue;
        }

        if ([token isEqualToString:@"{升级提醒}"] || [token isEqualToString:@"{升级福利}"]) {
            NSString *trimmed = [out stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if ([trimmed isEqualToString:token]) {
                NSRange separator = [value rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"：:\n"]];
                if (separator.location != NSNotFound && separator.location > 0 &&
                    [value characterAtIndex:separator.location] != '\n') {
                    NSString *updated = [value stringByReplacingCharactersInRange:NSMakeRange(0, separator.location) withString:title];
                    return [out stringByReplacingOccurrencesOfString:token withString:updated];
                }
                return out;
            }
        }
        NSString *updated = WXNoticeLineWithTitle(out, field.location, title);
        NSInteger delta = (NSInteger)updated.length - (NSInteger)out.length;
        NSInteger nextPos = (NSInteger)NSMaxRange(close) + delta;
        out = updated;
        pos = nextPos > (NSInteger)pos ? (NSUInteger)nextPos : (pos + 1);
    }
    return out;
}

static NSString *WXCompressBlankLines(NSString *s) {
    if (s.length == 0) return @"";
    NSString *out = s;
    while ([out rangeOfString:@"\n\n\n"].location != NSNotFound) {
        out = [out stringByReplacingOccurrencesOfString:@"\n\n\n" withString:@"\n\n"];
    }
    return out;
}

/// 把有序文案块拼成模板字符串。只有 enabled 的块参与。
/// spacing=NO 用单换行（客户收到一行一行，和设置里一致）；YES 用双换行（块间空一行）。
static NSString *WXNoticeBlocksToTemplate(NSArray<NSDictionary *> *blocks, BOOL spacing) {
    NSMutableArray *parts = [NSMutableArray array];
    for (NSDictionary *b in blocks) {
        if (![b[@"enabled"] boolValue]) continue;
        NSString *text = b[@"text"] ?: @"";
        if (text.length == 0) continue;
        [parts addObject:text];
    }
    return [parts componentsJoinedByString:(spacing ? @"\n\n" : @"\n")];
}

static NSString *WXCustomBlocksText(NSArray<NSDictionary *> *blocks, BOOL spacing) {
    NSMutableArray *parts = [NSMutableArray array];
    for (NSDictionary *b in blocks) {
        if (![b[@"enabled"] boolValue]) continue;
        NSString *title = b[@"title"] ?: @"";
        NSString *content = b[@"content"] ?: @"";
        if (title.length == 0 && content.length == 0) continue;
        NSString *line = title.length > 0
            ? [NSString stringWithFormat:@"%@\n%@", title, content]
            : content;
        [parts addObject:line];
    }
    return [parts componentsJoinedByString:(spacing ? @"\n\n" : @"\n")];
}

+ (NSString *)renderMemberLinkTemplate:(NSString *)templateText forLink:(NSString *)shortLink {
    NSString *cleanLink = [shortLink isKindOfClass:[NSString class]]
        ? [shortLink stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]
        : @"";
    NSString *tpl = [templateText isKindOfClass:[NSString class]] ? templateText : @"";
    if (![tpl stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].length) {
        tpl = kWXDefaultMemberLinkTemplate;
    }
    if (!cleanLink.length) {
        return tpl;
    }
    if ([tpl rangeOfString:@"{专属短链}"].location != NSNotFound) {
        return [tpl stringByReplacingOccurrencesOfString:@"{专属短链}" withString:cleanLink];
    }
    // 渲染兜底：若模板被误删 {专属短链} 占位符，自动换行追加短链，确保绝不发空链
    NSString *trimmedEnd = [tpl stringByTrimmingCharactersInSet:[NSCharacterSet newlineCharacterSet]];
    return [NSString stringWithFormat:@"%@\n%@", trimmedEnd, cleanLink];
}

- (NSString *)renderMemberLinkMessageForLink:(NSString *)shortLink {
    return [[self class] renderMemberLinkTemplate:self.memberLinkTemplate forLink:shortLink];
}

- (NSString *)renderWithName:(NSString *)name
                      points:(NSInteger)points
                      meters:(NSInteger)meters
                        rank:(NSUInteger)rank
                  referrals:(NSUInteger)referrals
                       delta:(NSInteger)delta
                  metersDelta:(NSInteger)metersDelta
                        note:(NSString *)note
                       isAdd:(BOOL)isAdd
                 templateOverride:(NSString *)templateOverride
                     freight:(NSDictionary *)freight {
    return [self renderWithName:name points:points meters:meters rank:rank referrals:referrals
                          delta:delta metersDelta:metersDelta note:note isAdd:isAdd
               templateOverride:templateOverride freight:freight memberShortLink:nil];
}

- (NSString *)renderWithName:(NSString *)name
                      points:(NSInteger)points
                      meters:(NSInteger)meters
                        rank:(NSUInteger)rank
                  referrals:(NSUInteger)referrals
                       delta:(NSInteger)delta
                  metersDelta:(NSInteger)metersDelta
                        note:(NSString *)note
                       isAdd:(BOOL)isAdd
                 templateOverride:(NSString *)templateOverride
                     freight:(NSDictionary *)freight
             memberShortLink:(NSString *)memberShortLink {
    NSDictionary *lv = [self levelForMeters:meters];
    NSString *template = templateOverride ?: (isAdd ? [self purchaseNoticeTemplate] : nil);
    if (!template.length && self.noticeUseBlocks) {
        NSArray *blocks = isAdd ? self.noticeBlocks : self.subNoticeBlocks;
        // v0.13.5：「客户通知显示排名」是排名的唯一权威开关。
        // 之前打开它只让 {排名行} 有内容，但 rank 块本身默认 enabled=NO 会被整块跳过，
        // 拼出来的模板里根本没有 {排名行}，客户通知里自然看不到排名。
        NSMutableArray *effective = [NSMutableArray arrayWithCapacity:blocks.count];
        for (NSDictionary *b in blocks) {
            if ([b[@"key"] isEqualToString:@"rank"]) {
                NSMutableDictionary *m = [b mutableCopy];
                m[@"enabled"] = @(self.showRankInNotice);
                [effective addObject:m];
            } else {
                [effective addObject:b];
            }
        }
        template = WXNoticeBlocksToTemplate(effective, self.blockSpacing);
    }
    if (template.length == 0) {
        template = isAdd
            ? (self.noticeTemplate.length > 0 ? self.noticeTemplate : kWXDefaultNoticeTemplate)
            : (self.subNoticeTemplate.length > 0 ? self.subNoticeTemplate : kWXDefaultSubNoticeTemplate);
    }
    // 模板库的整段模板原样渲染：设置里长什么样，客户就收到什么样（不擅自插空行）。

    NSInteger absDelta = delta < 0 ? -delta : delta;
    NSInteger absMeters = metersDelta < 0 ? -metersDelta : metersDelta;

    NSString *rankLine = @"";
    NSString *rankValue = @"";
    if (self.showRankInNotice) {
        NSString *title = self.noticeRankTitle.length ? self.noticeRankTitle : kWXDefaultNoticeRankTitle;
        rankLine = [NSString stringWithFormat:@"%@：第 %lu 名[强]", title, (unsigned long)rank];
        rankValue = [NSString stringWithFormat:@"%lu", (unsigned long)rank];
    }

    NSDictionary *upgrade = [self upgradeNoticeVariablesForMeters:meters];
    NSInteger balance = [freight[@"balance"] integerValue];
    NSString *expiration = freight.count ? [WXFreightStore expirationSummaryForAccount:freight] : @"";
    NSString *cleanShortLink = (isAdd && self.showMemberLinkInNotice && [WXPointsStore isValidMemberShortLink:memberShortLink])
        ? [memberShortLink stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]
        : @"";
    NSDictionary *vars = @{
        @"{客户名}":   name.length > 0 ? name : self.salutationFallback,
        @"{称呼}":     name.length > 0 ? name : self.salutationFallback,
        @"{本次米数}": [NSString stringWithFormat:@"%ld", (long)absMeters],
        @"{本次积分}": [NSString stringWithFormat:@"%ld", (long)absDelta],
        @"{当前积分}": [NSString stringWithFormat:@"%ld", (long)points],
        @"{累计米数}": [NSString stringWithFormat:@"%ld", (long)meters],
        @"{等级}":     lv[@"name"] ?: @"—",
        @"{等级福利}": lv[@"benefit"] ?: @"—",
        @"{累计推荐人数}":self.showReferralCountInNotice ? @(referrals).stringValue : @"",
        @"{排名行}":   rankLine,
        @"{排名}":     rankValue,
        @"{升级提醒}": upgrade[@"{升级提醒}"],
        @"{升级福利}": upgrade[@"{升级福利}"],
        @"{自定义内容}": WXCustomBlocksText(self.customBlocks, self.blockSpacing),
        @"{备注}":     note ?: @"",
        @"{运费补贴余额}": [WXFreightStore amountFromCents:balance],
        @"{运费有效期限}": expiration,
        @"{专属短链}": cleanShortLink,
        @"{商城网址}": cleanShortLink.length ? cleanShortLink : ([WXSyncService currentMallURL] ?: @"")
    };

    NSCharacterSet *whitespace = NSCharacterSet.whitespaceAndNewlineCharacterSet;
    NSMutableArray<NSString *> *renderedLines = [NSMutableArray array];
    NSMutableArray *sourceLines = [[template componentsSeparatedByString:@"\n"] mutableCopy];
    BOOL hasLegacyMallUrlLine = NO;
    for (NSUInteger i = 0; i < sourceLines.count; i++) {
        NSString *line = sourceLines[i];
        if ([line containsString:@"{商城网址}"]) {
            hasLegacyMallUrlLine = YES;
            // 统一将历史采购模板的 {商城网址} 视为专属短链位，避免回退普通首页链接
            sourceLines[i] = [line stringByReplacingOccurrencesOfString:@"{商城网址}" withString:@"{专属短链}"];
        }
    }
    BOOL hasShortLinkSlot = [template containsString:@"{专属短链}"] || hasLegacyMallUrlLine;
    if (isAdd && self.showMemberLinkInNotice && cleanShortLink.length > 0 && !hasShortLinkSlot) {
        NSUInteger upgradeIdx = NSNotFound;
        if (self.showUpgradeReminder && [upgrade[@"{升级提醒}"] length] > 0) {
            upgradeIdx = [sourceLines indexOfObjectPassingTest:^BOOL(NSString *line, NSUInteger index, BOOL *stop) {
                return [line containsString:@"{升级提醒}"];
            }];
        }
        NSUInteger insertAt = NSNotFound;
        if (upgradeIdx != NSNotFound) {
            insertAt = upgradeIdx + 1;
        } else {
            NSUInteger fallbackAnchor = [sourceLines indexOfObjectPassingTest:^BOOL(NSString *line, NSUInteger index, BOOL *stop) {
                return [line containsString:@"{等级福利}"];
            }];
            if (fallbackAnchor == NSNotFound) {
                fallbackAnchor = [sourceLines indexOfObjectPassingTest:^BOOL(NSString *line, NSUInteger index, BOOL *stop) {
                    return [line containsString:@"{等级}"];
                }];
            }
            if (fallbackAnchor != NSNotFound) {
                insertAt = fallbackAnchor + 1;
            } else {
                // 兜底：插在末尾非空落款行前的空行之前（忽略动态占位符行）
                NSUInteger lastFooter = NSNotFound;
                for (NSInteger idx = (NSInteger)sourceLines.count - 1; idx >= 0; idx--) {
                    NSString *t = [sourceLines[(NSUInteger)idx] stringByTrimmingCharactersInSet:whitespace];
                    if (t.length > 0 && ![t hasPrefix:@"{"]) {
                        lastFooter = (NSUInteger)idx;
                        break;
                    }
                }
                if (lastFooter != NSNotFound && lastFooter > 0 &&
                    [[sourceLines[lastFooter - 1] stringByTrimmingCharactersInSet:whitespace] length] == 0) {
                    insertAt = lastFooter - 1;
                } else {
                    insertAt = lastFooter != NSNotFound ? lastFooter : sourceLines.count;
                }
            }
        }
        [sourceLines insertObject:@"会员商城：{专属短链}" atIndex:insertAt];
    }
    if (isAdd && self.showReferralCountInNotice && ![template containsString:@"{累计推荐人数}"]) {
        NSUInteger insert = [sourceLines indexOfObjectPassingTest:^BOOL(NSString *line, NSUInteger index, BOOL *stop) {
            return [line containsString:@"{升级提醒}"] || [line containsString:@"{自定义内容}"];
        }];
        if (insert == NSNotFound) insert = sourceLines.count;
        [sourceLines insertObject:@"伙伴推荐：{累计推荐人数} 人 [握手]" atIndex:insert];
    }
    if (isAdd && (self.showFreightBalanceInNotice || self.showFreightExpiryInNotice)) {
        NSUInteger anchor = [sourceLines indexOfObjectPassingTest:^BOOL(NSString *line, NSUInteger index, BOOL *stop) {
            return [line containsString:@"{累计推荐人数}"];
        }];
        if (anchor == NSNotFound) anchor = [sourceLines indexOfObjectPassingTest:^BOOL(NSString *line, NSUInteger index, BOOL *stop) {
            return [line containsString:@"{当前积分}"];
        }];
        NSUInteger index = anchor == NSNotFound ? sourceLines.count : anchor + 1;
        if (self.showFreightBalanceInNotice && ![template containsString:@"{运费补贴余额}"]) {
            [sourceLines insertObject:@"运费补贴：{运费补贴余额} 元" atIndex:index++];
        }
        if (self.showFreightExpiryInNotice && ![template containsString:@"{运费有效期限}"]) {
            [sourceLines insertObject:@"有效期限：{运费有效期限}" atIndex:index];
        }
    }
    for (NSString *rawLine in sourceLines) {
        NSString *line = rawLine;
        if ([line containsString:@"{专属短链}"] && !cleanShortLink.length) {
            NSString *withoutToken = [[line stringByReplacingOccurrencesOfString:@"{专属短链}" withString:@""]
                stringByTrimmingCharactersInSet:whitespace];
            // 独立商城短链行（如「会员商城：{专属短链}」「商城入口:{专属短链}」）无短链时整行跳过；
            // 若自定义模板将其他正文与 {专属短链} 写在同一行，仅移除短链占位符保留正文。
            if (!withoutToken.length ||
                [withoutToken rangeOfString:@"^(?:会员商城|商城入口|商城网址|专属短链|专属链接)[：:]?\\z"
                                    options:NSRegularExpressionSearch].location == 0) {
                continue;
            }
            line = withoutToken;
        }
        if (([line containsString:@"{运费补贴余额}"] && (!self.showFreightBalanceInNotice || !freight.count)) ||
            ([line containsString:@"{运费有效期限}"] && (!self.showFreightExpiryInNotice || !expiration.length))) continue;
        if ((!self.showReferralCountInNotice && [line containsString:@"{累计推荐人数}"]) ||
            (!self.showRankInNotice && ([line containsString:@"{排名行}"] || [line containsString:@"{排名}"])) ||
            (!self.showUpgradeReminder && ([line containsString:@"{升级提醒}"] || [line containsString:@"{升级福利}"]))) continue;
        NSString *rendered = isAdd && self.noticeFieldTitles.count
            ? WXNoticeLineWithCustomTitle(line, vars, self.noticeFieldTitles) : line;
        // 单次扫描替换占位符，避免字段值包含 {…} 时因 NSDictionary 遍历顺序产生二次替换
        rendered = WXReplaceNoticeTokens(rendered, vars);
        BOOL empty = ![rendered stringByTrimmingCharactersInSet:whitespace].length;
        BOOL manualBlank = ![line stringByTrimmingCharactersInSet:whitespace].length;
        if (isAdd && empty && !manualBlank) continue;
        if (!isAdd && empty && !self.blockSpacing) continue;
        [renderedLines addObject:rendered];
    }
    NSString *out = [renderedLines componentsJoinedByString:@"\n"];
    // v0.13.5：整段模板（模板库/自由编辑）里若没写 {排名行} 占位符，
    // 打开「客户通知显示排名」原本不会有任何效果。这里在「当前积分」那一行后面补上排名，
    // 保证"开关打开 -> 客户就能看到排名"，不用再去改模板加占位符。
    if (self.showRankInNotice && rankLine.length > 0
        && ![out containsString:rankLine] && ![template containsString:@"{排名}"]) {
        NSArray *lines = [out componentsSeparatedByString:@"\n"];
        NSMutableArray *merged = [NSMutableArray arrayWithCapacity:lines.count + 1];
        NSInteger insertAt = -1;
        for (NSString *line in lines) {
            [merged addObject:line];
            if (insertAt < 0 && [line rangeOfString:@"当前积分"].location != NSNotFound) {
                insertAt = (NSInteger)merged.count;
            }
        }
        if (insertAt < 0) insertAt = (NSInteger)merged.count;
        [merged insertObject:rankLine atIndex:(NSUInteger)insertAt];
        out = [merged componentsJoinedByString:@"\n"];
    }
    return WXCompressBlankLines(out);
}

- (NSString *)renderNoticeForWxid:(NSString *)wxid
                            delta:(NSInteger)delta
                           meters:(NSInteger)meters
                             note:(NSString *)note {
    return [self renderNoticeForWxid:wxid delta:delta meters:meters note:note isAdd:delta >= 0];
}

- (NSString *)renderNoticeForWxid:(NSString *)wxid
                            delta:(NSInteger)delta
                           meters:(NSInteger)meters
                             note:(NSString *)note
                            isAdd:(BOOL)isAdd {
    WXPointsStore *store = [WXPointsStore sharedStore];
    NSInteger pts = [store pointsForWxid:wxid];
    NSInteger totalMeters = [store metersForWxid:wxid];
    NSUInteger rank = [store rankForWxid:wxid];
    NSString *name = [WXContactHelper salutationForWxid:wxid
                                                options:self.salutationOptions
                                               fallback:self.salutationFallback];
    return [self renderWithName:name
                         points:pts
                         meters:totalMeters
                           rank:rank
                      referrals:[store referralCountForWxid:wxid]
                          delta:delta
                     metersDelta:meters
                           note:note
                          isAdd:isAdd templateOverride:nil freight:isAdd && (self.showFreightBalanceInNotice || self.showFreightExpiryInNotice)
        ? [[WXFreightStore shared] summaryForCustomer:wxid at:NSDate.date] : nil
                memberShortLink:isAdd && self.showMemberLinkInNotice ? [store memberShortLinkForWxid:wxid] : nil];
}

- (NSString *)previewNoticeForWxid:(NSString *)wxid
                             delta:(NSInteger)delta
                            meters:(NSInteger)meters
                              note:(NSString *)note
                             isAdd:(BOOL)isAdd {
    WXPointsStore *store = [WXPointsStore sharedStore];
    NSInteger pts = [store pointsForWxid:wxid] + delta;
    NSInteger totalMeters = [store metersForWxid:wxid] + meters;
    if (totalMeters < 0) totalMeters = 0;
    NSString *name = [WXContactHelper salutationForWxid:wxid
                                                options:self.salutationOptions
                                               fallback:self.salutationFallback];
    return [self renderWithName:name
                         points:pts
                         meters:totalMeters
                           rank:[store rankForWxid:wxid]
                      referrals:[store referralCountForWxid:wxid]
                          delta:delta
                     metersDelta:meters
                           note:note
                          isAdd:isAdd templateOverride:nil freight:isAdd && (self.showFreightBalanceInNotice || self.showFreightExpiryInNotice)
        ? [[WXFreightStore shared] summaryForCustomer:wxid at:NSDate.date] : nil
                memberShortLink:isAdd && self.showMemberLinkInNotice ? [store memberShortLinkForWxid:wxid] : nil];
}

- (NSString *)previewNoticeText {
    return [self previewPurchaseNoticeTemplate:nil];
}

- (NSString *)previewPurchaseNoticeTemplate:(NSString *)text {
    return [self renderWithName:[self previewSalutation]
                         points:2400
                         meters:2600
                           rank:8
                      referrals:3
                          delta:2000
                     metersDelta:2000
                           note:@"预览备注（不会发送）"
                          isAdd:YES templateOverride:text freight:@{@"balance":@0}
                memberShortLink:self.showMemberLinkInNotice ? @"https://zyibo.cn/abU" : nil];
}

#pragma mark - 已入账通知（只读重建）

- (NSString *)purchaseNoticeForCustomer:(NSString *)customer orderID:(NSString *)orderID {
    WXPointsStore *store = WXPointsStore.sharedStore;
    NSString *owner = [store resolvedWxidForWxid:customer];
    if (!owner.length || WXMemberRecoveryBlocked()) return nil;
    NSDictionary *latest = nil;
    for (NSDictionary *order in [WXOrderStore ordersForCustomer:owner status:@"confirmed"]) {
        if ([order[@"default_points"] integerValue] <= 0) continue;
        if (orderID.length && ![order[@"order_id"] isEqual:orderID]) continue;
        if (!latest || [order[@"confirmed_date"] compare:latest[@"confirmed_date"]] == NSOrderedDescending) latest = order;
    }
    if (!orderID.length) {
        NSDictionary *plain = [store latestStandalonePurchase:owner];
        if (plain && (!latest || [plain[@"stamp"] doubleValue] > [latest[@"confirmed_date"] timeIntervalSince1970])) {
            return [self renderNoticeForWxid:owner delta:[plain[@"delta"] integerValue] meters:[plain[@"meters"] integerValue]
                note:plain[@"note"] ?: @"" isAdd:YES];
        }
    }
    if (!latest || [latest[@"default_points"] integerValue] <= 0) return nil;
    return [self renderNoticeForWxid:owner delta:[latest[@"points_awarded"] integerValue]
        meters:[latest[@"default_points"] integerValue] note:latest[@"remark"] ?: @"" isAdd:YES];
}

// 回调和超时均在主线程竞争同一个出口，迟到的短链仅缓存，不再回填。
- (void)prepareNoticeLinkForCustomer:(NSString *)customer enabled:(BOOL)enabled completion:(void (^)(void))completion {
    if (!enabled || self.testMode || !self.showMemberLinkInNotice || !customer.length ||
        [WXPointsStore.sharedStore memberShortLinkForWxid:customer].length || !WXSyncService.sharedService.hasRepKey) {
        completion();
        return;
    }
    __block void (^pending)(void) = [completion copy];
    void (^finish)(void) = ^{
        void (^callback)(void) = pending;
        pending = nil;
        if (callback) callback();
    };
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), finish);
    [WXSyncService.sharedService fetchMemberLinkForWxid:customer completion:^(NSString *link, NSError *error) {
        finish();
    }];
}

@end
