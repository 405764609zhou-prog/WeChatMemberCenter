#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <math.h>
#import "../WeChatPointsTweak/WXMemberWorkbenchVC.h"
#import "../WeChatPointsTweak/WXMemberCustomerVC.h"
#import "../WeChatPointsTweak/WXPointsStore.h"
#import "../WeChatPointsTweak/WXSettings.h"
#import "../WXLocalRecovery.h"
#import "../WeChatPointsTweak/WXMemberCommand.h"
#import "../WeChatPointsTweak/WXSettingsVC.h"
#import "../WeChatPointsTweak/WXInputHelper.h"
#import "../WeChatPointsTweak/WXContactHelper.h"
#import "../WeChatPointsTweak/WXUIHelper.h"
#import "../WeChatPointsTweak/WXMemberUI.h"
#import "../WeChatPointsTweak/WXSyncService.h"
#import "../WeChatPointsTweak/WXAppLock.h"
#import "../WeChatPointsTweak/WXFreightStore.h"
#import "../WeChatPointsTweak/WXConfig.h"
#import "../WeChatPointsTweak/WXOrderEngine.h"
#import "../WeChatPointsTweak/WXOrderCoordinator.h"
#import "../WeChatPointsTweak/WXOrderStore.h"
#import "../WeChatPointsTweak/WXSalesSlipRenderer.h"
#import "../WeChatPointsTweak/WXSalesOrderDraft.h"
#import "../WeChatPointsTweak/WXSalesSlipTemplates.h"
#import "../Repurchase/WXRepurchaseCommon.h"
#import "../Repurchase/WXRepurchaseEngine.h"

@interface WXRepurchaseEngine (ReviewSmoke)
+ (NSDictionary *)recoveryStatsForScope:(WXRepReviewScope)scope history:(NSArray *)history
                               database:(NSDictionary *)db now:(NSDate *)now;
@end
#import "../Repurchase/WXRepurchaseBall.h"
#import "../Repurchase/WXRepurchaseVC.h"
#import "../Repurchase/WXRepAI.h"

@interface WXPointsStore (SmokeTransactions)
- (BOOL)commitFiles_unlocked:(NSArray<NSString *> *)paths preferences:(NSArray<NSString *> *)keys
                      apply:(BOOL (^)(void))apply error:(NSError **)error;
- (NSDictionary *)syncEventDictionaryWithRecordID:(NSString *)recordID wxid:(NSString *)wxid
    delta:(NSInteger)delta meters:(NSInteger)meters kind:(NSString *)kind
    note:(NSString *)note stamp:(NSTimeInterval)stamp;
- (NSString *)fileTransactionPath;
- (NSString *)cloudSeenPath;
- (NSString *)cloudCheckpointPath;
- (NSString *)transactionSyncPath;
@end

@interface SmokeCloudPointsStore : WXPointsStore
@end

@implementation SmokeCloudPointsStore
- (NSString *)dataDirectory {
    NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:@"smoke-cloud-ledger"];
    [NSFileManager.defaultManager createDirectoryAtPath:path withIntermediateDirectories:YES attributes:nil error:nil];
    return path;
}
- (NSDictionary *)syncEventDictionaryWithRecordID:(NSString *)recordID wxid:(NSString *)wxid
    delta:(NSInteger)delta meters:(NSInteger)meters kind:(NSString *)kind
    note:(NSString *)note stamp:(NSTimeInterval)stamp {
    return @{};
}
@end

@interface SmokeMessageWrap : NSObject
@property (nonatomic, copy) NSString *m_nsContent;
@property (nonatomic, copy) NSString *m_nsFromUsr;
@property (nonatomic, copy) NSString *m_nsToUsr;
@property (nonatomic, copy) NSString *m_nsMsgLocalID;
@property (nonatomic, assign) NSUInteger m_uiCreateTime;
@end
@implementation SmokeMessageWrap
@end

@interface CMessageMgr : NSObject
@property (nonatomic, assign) NSUInteger passthroughCount;
- (void)AsyncOnAddMsg:(id)a MsgWrap:(id)wrap;
@end
@implementation CMessageMgr
- (void)AsyncOnAddMsg:(id)a MsgWrap:(id)wrap {
    self.passthroughCount += 1;
}
@end

@interface NSObject (MemberCenterSmokeDraft)
- (void)adoptDraftAtIndex:(NSUInteger)index;
@end

@interface SmokeChatContact : NSObject
@property (nonatomic, copy) NSString *userName;
@property (nonatomic, copy) NSString *nickName;
@property (nonatomic, copy) NSString *aliasName;
@property (nonatomic, copy) NSString *remark;
@property (nonatomic, copy) NSString *m_nsRemark;
@property (nonatomic, copy) NSString *m_nsNickName;
@property (nonatomic, assign) NSInteger sex;
@end
@implementation SmokeChatContact
@end

@interface CContactMgr : NSObject
@end
@implementation CContactMgr
+ (instancetype)getInstance { return [self new]; }
- (id)getContactByName:(NSString *)account {
    SmokeChatContact *contact = [SmokeChatContact new];
    contact.userName = @"fixture-direct-chat";
    if ([account isEqualToString:@"fixture-known-name"]) {
        contact.userName = account;
        contact.nickName = @"测试会员";
        contact.aliasName = @"fixture_visible_id";
        contact.remark = @"测试备注";
        contact.sex = 2;
    } else if ([account isEqualToString:@"fixture-r2-h6-hydration"]) {
        contact.userName = account;
        contact.m_nsRemark = @"水合备注张总";
        contact.m_nsNickName = @"水合昵称";
        contact.sex = 1;
    } else if ([account isEqualToString:@"fixture-known-gender"]) {
        contact.userName = account;
        contact.nickName = @"张三";
        contact.sex = 1;
    } else if ([account isEqualToString:@"fixture-no-gender"]) {
        contact.userName = account;
        contact.nickName = @"微信昵称";
    }
    return contact;
}
@end

@interface BaseMsgContentViewController : UIViewController
@property (nonatomic, strong) SmokeChatContact *contact;
@end
@implementation BaseMsgContentViewController
@end

@interface MMMsgLogicManager : NSObject
@end
@implementation MMMsgLogicManager
+ (void)PushOtherBaseMsgControllerByContact:(SmokeChatContact *)contact
                         navigationController:(UINavigationController *)navigation animated:(BOOL)animated {
    BaseMsgContentViewController *chat = [BaseMsgContentViewController new];
    chat.contact = contact;
    [navigation pushViewController:chat animated:animated];
}
@end

@interface MemberCenterSmoke : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@property (nonatomic) BOOL didStartSmoke;
@property (nonatomic, strong) NSMutableArray<NSString *> *failures;
@property (nonatomic, strong) NSMutableString *progress;
@property (nonatomic, copy) NSSet<NSString *> *previewNames;
@property (nonatomic) NSTimeInterval startedAt;
@end

@interface MemberCenterSmokeSceneDelegate : UIResponder <UIWindowSceneDelegate>
@property (nonatomic, strong) UIWindow *window;
@end

@interface WXSettingsVC (MemberCenterSmokeDesign)
+ (UIViewController *)editorForTitle:(NSString *)title sections:(NSArray<NSString *> *)sections;
- (void)editPurchaseNoticeInNavigation:(UINavigationController *)navigation;
@end

@interface NSObject (MemberCenterSmokeFreightSettings)
- (void)editExpirationDay;
+ (NSDictionary *)deliverOneStepOrderForSmoke:(NSDictionary *)order
                                   lockedChat:(NSString *)chat
                             resolvedCustomer:(NSString *)customer
                                     pagePNGs:(NSArray<NSData *> *)pagePNGs
                                   pageImages:(NSArray<UIImage *> *)pageImages
                             textFallbackOnly:(BOOL)textFallbackOnly;
@end

static NSIndexPath *SmokeRowWithTitle(UITableView *table, NSString *title) {
    for (NSInteger section = 0; section < table.numberOfSections; section++) {
        for (NSInteger row = 0; row < [table numberOfRowsInSection:section]; row++) {
            NSIndexPath *path = [NSIndexPath indexPathForRow:row inSection:section];
            UITableViewCell *cell = [table.dataSource tableView:table cellForRowAtIndexPath:path];
            if ([cell.textLabel.text isEqualToString:title]) return path;
        }
    }
    return nil;
}

static UIControl *FollowUpControlInView(UIView *view) {
    if ([view isKindOfClass:[UIControl class]] && [view.accessibilityLabel isEqualToString:@"今日跟进"]) {
        return (UIControl *)view;
    }
    for (UIView *child in view.subviews) {
        UIControl *control = FollowUpControlInView(child);
        if (control) return control;
    }
    return nil;
}

static NSUInteger CountIdentifier(UIView *view, NSString *identifier) {
    NSUInteger count = [view.accessibilityIdentifier isEqualToString:identifier] && !view.hidden ? 1 : 0;
    for (UIView *child in view.subviews) count += CountIdentifier(child, identifier);
    return count;
}

static UIView *FirstViewOfClass(UIView *root, Class type) {
    if ([root isKindOfClass:type]) return root;
    for (UIView *child in root.subviews) {
        UIView *found = FirstViewOfClass(child, type);
        if (found) return found;
    }
    return nil;
}

static void CollectLabelsInView(UIView *view, NSMutableArray<UILabel *> *out) {
    if (!view || view.hidden) return;
    if ([view isKindOfClass:[UILabel class]]) [out addObject:(UILabel *)view];
    for (UIView *child in view.subviews) CollectLabelsInView(child, out);
}

static UIButton *FindButtonContaining(UIView *view, NSString *needle) {
    if (!view || view.hidden) return nil;
    if ([view isKindOfClass:[UIButton class]]) {
        UIButton *btn = (UIButton *)view;
        NSString *title = [btn titleForState:UIControlStateNormal] ?: @"";
        if ([title containsString:needle]) return btn;
    }
    for (UIView *child in view.subviews) {
        UIButton *found = FindButtonContaining(child, needle);
        if (found) return found;
    }
    return nil;
}

static UIView *ViewWithIdentifier(UIView *view, NSString *identifier) {
    if ([view.accessibilityIdentifier isEqualToString:identifier]) return view;
    for (UIView *child in view.subviews) {
        UIView *match = ViewWithIdentifier(child, identifier);
        if (match) return match;
    }
    return nil;
}

@implementation MemberCenterSmoke

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
    self.failures = [NSMutableArray array];
    self.progress = [NSMutableString string];
    self.startedAt = NSProcessInfo.processInfo.systemUptime;
    NSString *previews = NSProcessInfo.processInfo.environment[@"MEMBER_CENTER_SMOKE_PREVIEWS"];
    if (previews) self.previewNames = [NSSet setWithArray:[previews componentsSeparatedByString:@" "]];
    return YES;
}

- (UISceneConfiguration *)application:(UIApplication *)application
configurationForConnectingSceneSession:(UISceneSession *)connectingSceneSession
                              options:(UISceneConnectionOptions *)options {
    UISceneConfiguration *config = [[UISceneConfiguration alloc] initWithName:@"Default Configuration"
                                                                 sessionRole:connectingSceneSession.role];
    config.delegateClass = [MemberCenterSmokeSceneDelegate class];
    return config;
}

- (void)attachToWindowScene:(UIWindowScene *)windowScene {
    if (self.window) return;
    [self recordStage:@"Create the workbench window"];
    self.window = [[UIWindow alloc] initWithWindowScene:windowScene];
    self.window.rootViewController = [[UINavigationController alloc] initWithRootViewController:[WXMemberWorkbenchVC new]];
    [self.window makeKeyAndVisible];
}

- (void)startSmokeIfNeeded {
    if (self.didStartSmoke) return;
    self.didStartSmoke = YES;
    dispatch_async(dispatch_get_main_queue(), ^{ [self exerciseMemberCenter]; });
}

- (void)check:(BOOL)ok message:(NSString *)message {
    if (!ok) [self.failures addObject:message];
}

- (void)recordStage:(NSString *)name {
    NSTimeInterval elapsed = NSProcessInfo.processInfo.systemUptime - self.startedAt;
    [self.progress appendFormat:@"+%.1fs %@\n", elapsed, name];
    NSString *path = [NSHomeDirectory() stringByAppendingPathComponent:@"Documents/member-center-progress.txt"];
    if (![self.progress writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil]) {
        NSLog(@"Smoke progress could not be written: %@", name);
    }
}

- (void)verifyBentoMetricLayout {
    [self recordStage:@"Check numeric and unit layout at three widths"];
    NSArray<NSString *> *values = @[@"100", @"10,000", @"100,000", @"1,000,000", @"10,000,000", @"100,000,000"];
    NSArray<NSString *> *titles = @[@"会员人数", @"累计采购", @"当前总积分"];
    NSArray<NSString *> *units = @[@"人", @"米", @"分"];
    for (NSNumber *width in @[@280, @335, @390]) {
        NSMutableArray<WXUIBentoMetricView *> *metrics = [NSMutableArray array];
        for (NSString *title in titles) {
            [metrics addObject:[[WXUIBentoMetricView alloc] initWithTitle:title symbol:@"chart.bar" tint:nil]];
        }
        WXUIBentoGridCard *card = [[WXUIBentoGridCard alloc] initWithMetrics:metrics title:@"累计概览"];
        card.frame = CGRectMake(0, 0, width.doubleValue, 420);
        for (NSString *value in values) {
            for (NSUInteger index = 0; index < metrics.count; index++) {
                [metrics[index] setValue:value unit:units[index] accentColor:nil];
            }
            [card setNeedsLayout];
            [card layoutIfNeeded];
            for (NSUInteger index = 0; index < metrics.count; index++) {
                UILabel *label = metrics[index].valueLabel;
                NSAttributedString *text = label.attributedText;
                NSString *display = [text.string stringByReplacingOccurrencesOfString:@"\u00A0" withString:@" "];
                NSString *expected = [NSString stringWithFormat:@"%@ %@", value, units[index]];
                CGFloat minimumWidth = text.size.width * (label.adjustsFontSizeToFitWidth ? label.minimumScaleFactor : 1.0);
                CGFloat availableWidth = CGRectGetWidth(label.bounds);
                [self check:[display isEqualToString:expected] && label.numberOfLines == 1 &&
                    availableWidth > 0 && minimumWidth <= availableWidth + 1.0
                    message:[NSString stringWithFormat:@"Bento metric %@ does not fit at %@pt (needs %.1fpt, has %.1fpt)",
                        expected, width, minimumWidth, availableWidth]];
            }
        }
    }
}

- (void)exerciseMemberCenter {
    [self verifyBackupSafety];
    [self verifyBentoMetricLayout];
    [self recordStage:@"Ledger, order notices, freight and data fixtures"];
    [self savePreview:@"14-workbench"];
    UIAlertController *query = [WXUIHelper queryResultAlertWithTitle:@"客户积分" message:@"当前积分：100"
        copyText:@"您好，您当前有 100 积分，会员等级为普通会员。"];
    [self check:[query.actions.firstObject.title isEqualToString:@"复制查询结果"] &&
        [query.message isEqualToString:@"当前积分：100"]
        message:@"The query popup did not offer one-tap copying"];
    WXSettings *settings = [WXSettings shared];
    [self check:!settings.showRankInNotice && !settings.showReferralCountInNotice &&
        !settings.showFreightBalanceInNotice && !settings.showFreightExpiryInNotice
        message:@"Notice rank, referral, freight balance, and expiry switches must default to OFF"];
    NSUInteger savedOptions = settings.salutationOptions;
    NSDictionary *savedTemplates = settings.memberNoticeTemplates;
    settings.memberNoticeTemplates = @{WXMemberPurchaseKind:@"{称呼}，{本次积分}"};
    for (NSArray *fixture in @[
        @[@(WXNoticeSalutationNickname), @"fixture-known-name", @"测试会员"],
        @[@(WXNoticeSalutationRemark), @"fixture-known-name", @"测试备注"],
        @[@(WXNoticeSalutationGender), @"fixture-known-name", @"老板娘"],
        @[@(WXNoticeSalutationGender), @"fixture-known-gender", @"老板"],
        @[@(WXNoticeSalutationNickname | WXNoticeSalutationGender), @"fixture-known-gender", @"张三老板"],
        @[@(WXNoticeSalutationNickname | WXNoticeSalutationGender), @"fixture-known-name", @"测试会员老板娘"],
        @[@(WXNoticeSalutationRemark | WXNoticeSalutationNickname | WXNoticeSalutationGender), @"fixture-known-name", @"测试备注老板娘"],
        @[@(WXNoticeSalutationRemark | WXNoticeSalutationNickname | WXNoticeSalutationGender), @"fixture-no-gender", @"微信昵称"],
        @[@(WXNoticeSalutationNickname), @"fixture-direct-chat", @"老板"],
        @[@(WXNoticeSalutationRemark), @"fixture-direct-chat", @"老板"],
        @[@(WXNoticeSalutationGender), @"fixture-unknown-name", @"老板"]
    ]) {
        settings.salutationOptions = [fixture[0] unsignedIntegerValue];
        NSString *prefix = [fixture[2] stringByAppendingString:@"，"];
        for (NSString *kind in @[WXMemberPurchaseKind, WXMemberRedemptionKind, WXMemberReturnKind]) {
            NSString *message = [settings memberNoticeForKind:kind customer:fixture[1] delta:10 meters:10 preview:NO];
            [self check:[message hasPrefix:prefix] message:[NSString stringWithFormat:@"Wrong salutation for %@ / %@", kind, fixture]];
        }
    }
    settings.salutationOptions = WXNoticeSalutationGender;
    settings.memberNoticeTemplates = savedTemplates;
    for (NSString *kind in @[WXMemberRedemptionKind, WXMemberReturnKind]) {
        NSString *message = [settings memberNoticeForKind:kind customer:nil delta:-10 meters:-10 preview:YES];
        [self check:[message hasPrefix:@"老板，"] && [message containsString:@"当前会员等级："]
            message:@"Redemption or return notice did not show the salutation and current level"];
    }
    settings.salutationOptions = savedOptions;
    UINavigationController *chatNavigation = [[UINavigationController alloc] initWithRootViewController:[UIViewController new]];
    [self check:![WXContactHelper openChatForWxid:@"fixture-wrong-chat" inNavigationController:chatNavigation] &&
        chatNavigation.viewControllers.count == 1 &&
        [WXContactHelper openChatForWxid:@"fixture-direct-chat" inNavigationController:chatNavigation] &&
        [WXContactHelper isChatForWxid:@"fixture-direct-chat" controller:chatNavigation.topViewController] &&
        ![WXContactHelper isChatForWxid:@"fixture-wrong-chat" controller:chatNavigation.topViewController]
        message:@"Chat navigation failed the exact account check"];
    WXPointsStore *store = [WXPointsStore sharedStore];
    NSString *customer = @"fixture-member-center";
    NSString *name = @"陈测试";
    [store setAlias:name forWxid:customer];
    [store addDelta:120 meters:120 forWxid:customer note:@"测试采购" raw:@"fixture-purchase"];
    [store flush];
    NSDictionary *levelBefore = [[WXSettings shared] levelForMeters:[store metersForWxid:customer]];
    [store addDelta:-20 meters:0 forWxid:customer note:@"测试扣分" raw:@"fixture-points"];
    NSDictionary *levelAfterDeduction = [[WXSettings shared] levelForMeters:[store metersForWxid:customer]];
    [store addDelta:-10 meters:-10 forWxid:customer note:@"测试退货" raw:@"fixture-return"];
    [store flush];

    [self check:[store pointsForWxid:customer] == 90 message:@"Unexpected remaining points"];
    NSUInteger queryOptions = settings.salutationOptions;
    settings.salutationOptions = WXNoticeSalutationNickname | WXNoticeSalutationGender;
    NSString *queryReply = [store customerQueryReplyForWxid:customer contactWxid:@"fixture-known-gender"];
    [self check:[queryReply hasPrefix:@"张三老板，"] && [queryReply containsString:@"90 积分"] &&
        [queryReply containsString:@"普通会员"]
        message:@"Customer query reply did not use the live contact salutation and the member ledger balance"];
    settings.salutationOptions = queryOptions;
    [self check:[store metersForWxid:customer] == 110 message:@"Unexpected net purchase meters"];
    [self check:[levelBefore isEqual:levelAfterDeduction] message:@"Points adjustment changed the member level"];
    [self verifyFailedSaveFor:customer store:store];
    NSDictionary *redemption = WXParseAccountingCommand(@"#兑换30", settings, NULL);
    [self check:[redemption[@"kind"] isEqualToString:WXMemberRedemptionKind] &&
        [redemption[@"delta"] integerValue] == -30 && [redemption[@"meters"] integerValue] == 0 &&
        !WXParseAccountingCommand(@"#兑换30米", settings, NULL) message:@"Invalid command classification"];
    for (NSString *command in @[@"#下单10", @"#下单10米"]) {
        NSDictionary *entry = WXParseAccountingCommand(command, settings, NULL);
        [self check:[entry[@"kind"] isEqual:WXMemberPurchaseKind] && [entry[@"delta"] integerValue] == 10 &&
            [entry[@"meters"] integerValue] == 10 message:[@"Incorrect purchase for " stringByAppendingString:command]];
    }
    NSDictionary *credit = WXParseAccountingCommand(@"#积分10米", settings, NULL);
    [self check:[credit[@"kind"] isEqualToString:WXMemberCreditKind] && [credit[@"delta"] integerValue] == 10 &&
        [credit[@"meters"] integerValue] == 0 && WXRecognizesAccountingCommand(@"#加10", settings) &&
        !WXParseAccountingCommand(@"#加10", settings, NULL) && !WXParseAccountingCommand(@"#积分+10", settings, NULL)
        message:@"Credits must not affect meters and previous commands must be retired"];
    NSString *previousPrefix = settings.prefix;
    settings.prefix = @"@";
    NSDictionary *referral = WXParseAccountingCommand(@"@推荐10", settings, NULL);
    NSDictionary *referralWithNote = WXParseAccountingCommand(@"@推荐1 张某", settings, NULL);
    [self check:[referral[@"kind"] isEqualToString:WXMemberReferralKind] && [referral[@"referralCount"] integerValue] == 10 &&
        [referral[@"delta"] integerValue] == 10 * settings.referralPointsPerPerson &&
        [referralWithNote[@"kind"] isEqualToString:WXMemberReferralKind] &&
        [referralWithNote[@"referralCount"] integerValue] == 1 &&
        [referralWithNote[@"delta"] integerValue] == settings.referralPointsPerPerson &&
        [referralWithNote[@"note"] isEqualToString:@"张某"] &&
        !WXParseAccountingCommand(@"@推荐11", settings, NULL) && !WXParseAccountingCommand(@"@推荐0", settings, NULL) &&
        !WXParseAccountingCommand(@"@推荐1米", settings, NULL) &&
        !WXParseAccountingCommand(@"#下单10", settings, NULL) message:@"Referral bounds, note, or configured prefix were not enforced"];
    settings.prefix = previousPrefix;
    BOOL referralSaved = [store addDelta:[referral[@"delta"] integerValue] meters:0 forWxid:customer
        note:referral[@"note"] raw:@"fixture-referral" kind:referral[@"kind"] effectiveDate:nil
        referralCount:10 referralRate:settings.referralPointsPerPerson error:NULL];
    WXPointsRecord *recent = [store recordsForWxid:customer limit:1].firstObject;
    [self check:referralSaved && [store referralCountForWxid:customer] == 10 &&
        recent.referralRate == settings.referralPointsPerPerson && [store metersForWxid:customer] == 110 &&
        [store reverseRecord:recent.recordID forWxid:customer error:NULL] &&
        ![store reverseRecord:recent.recordID forWxid:customer error:NULL] &&
        [store recordsForWxid:customer limit:1].firstObject.reversed && [store referralCountForWxid:customer] == 0 &&
        [store pointsForWxid:customer] == 90 message:@"Referral history or reversal did not preserve the ledger"];
    [self check:![store addDelta:-111 meters:-111 forWxid:customer note:@"" raw:@"" kind:WXMemberReturnKind error:NULL]
        message:@"Excessive return changed the ledger"];
    NSString *referralPreview = [settings previewMemberNoticeForKind:WXMemberReferralKind
        templateText:@"推荐 {本次推荐人数} 人，奖励 {本次推荐积分} 积分"];
    [self check:[referralPreview isEqualToString:[NSString stringWithFormat:@"推荐 1 人，奖励 %ld 积分",
        (long)settings.referralPointsPerPerson]] message:@"Referral editor preview did not render the current draft"];
    NSDictionary *returned = WXParseAccountingCommand(@"#退货100", settings, NULL);
    [self check:[returned[@"kind"] isEqual:WXMemberReturnKind] && [returned[@"meters"] integerValue] == -100 &&
        [returned[@"delta"] integerValue] == -100 && !WXParseAccountingCommand(@"#减10积分", settings, NULL)
        message:@"Retired deduction or unit-free return was not recognized correctly"];
    [self check:[store addDelta:-30 meters:0 forWxid:customer note:redemption[@"note"] raw:@"fixture-redemption"
        kind:WXMemberRedemptionKind error:NULL] && [store redemptionCountForWxid:customer] == 1 &&
        [store pointsForWxid:customer] == 60 && [store metersForWxid:customer] == 110 &&
        ![store addDelta:-61 meters:0 forWxid:customer note:@"余额不足" raw:@"fixture-reject"
            kind:WXMemberRedemptionKind error:NULL] && [store redemptionCountForWxid:customer] == 1
        message:@"Redemption changed meters or accepted an insufficient balance"];
    [store addDelta:30 meters:0 forWxid:customer note:@"补回测试积分" raw:@"fixture-credit"];
    NSArray *oldLevels = [settings.levels copy];
    [self check:[settings saveMemberLevels:@[@{@"min":@100, @"name":@"新等级"},
        @{@"min":@0, @"name":@"基础等级"}]] &&
        [[store customerQueryReplyForWxid:customer] containsString:@"新等级"]
        message:@"Existing ledger query did not reflect new saved tier rules"];
    NSString *memberCSV = [NSString stringWithContentsOfFile:[store exportCSVPath]
        encoding:NSUTF8StringEncoding error:NULL];
    [self check:[memberCSV containsString:@"会员等级,兑换次数"] && [memberCSV containsString:@"\"新等级\",1"]
        message:@"Existing customer export did not reflect the current tier and exchange count"];
    [self verifyCustomLevelsSurviveUpgrade:settings store:store];
    [self check:[settings saveMemberLevels:oldLevels] message:@"Could not restore fixture tier settings"];
    [self verifyReturnWeekWithSettings:settings store:store];
    [self verifyFreightAccount];
    [self verifyFreightNotices:settings customer:customer];

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.7 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [self checkFollowUpAndExportFor:customer name:name store:store];
    });
}

- (void)verifyBackupSafety {
    [self recordStage:@"Backup isolation and rollback checks"];
    [self check:WXMemberParseDrawerAmount(@"100000") == 100000 && WXMemberParseDrawerAmount(@"100001") == 0 &&
        WXMemberParseDrawerAmount(@"0") == 0 && WXMemberParseDrawerAmount(@"9.9") == 0
        message:@"Drawer accepted a value outside the Worker limit or rejected its boundary"];
    WXPointsStore *store = WXPointsStore.sharedStore;
    NSString *fixture = [[store dataDirectory] stringByAppendingPathComponent:@"fixture-unsafe.wxbackup"];
    NSString *hostKey = @"SmokeUnrelatedHostPreference";
    NSDictionary *invalid = @{@"schema":@"wxmember.fullbackup.v1", @"ledger":@{}, @"extraPrefs":@{hostKey:@"modified"}};
    BOOL wrote = [invalid writeToFile:fixture atomically:YES];
    id originalPreference = [NSUserDefaults.standardUserDefaults objectForKey:hostKey];
    BOOL imported = wrote && [store importFullBackupPackageFromURL:[NSURL fileURLWithPath:fixture] password:@"" error:nil];
    id afterPreference = [NSUserDefaults.standardUserDefaults objectForKey:hostKey];
    [self check:wrote && !imported && (originalPreference == afterPreference || [originalPreference isEqual:afterPreference])
        message:@"Unsafe backup preference escaped the allowlist"];
    [NSFileManager.defaultManager removeItemAtPath:fixture error:nil];

    NSString *claims = [[store dataDirectory] stringByAppendingPathComponent:@"wxpoints_pending_claim.plist"];
    NSData *before = [NSData dataWithContentsOfFile:claims];
    __block BOOL staged = NO;
    BOOL committed = [store commitFiles_unlocked:@[claims] preferences:@[] apply:^BOOL{
        staged = [@[@"fixture-uncommitted"] writeToFile:claims atomically:YES];
        return NO;
    } error:nil];
    NSData *after = [NSData dataWithContentsOfFile:claims];
    [self check:staged && !committed && (before == after || [before isEqualToData:after]) && !WXMemberRecoveryBlocked()
        message:@"A staged file was not rolled back after an injected write failure"];
}

- (void)verifyCustomLevelsSurviveUpgrade:(WXSettings *)settings store:(WXPointsStore *)store {
    NSString *path = [[store dataDirectory] stringByAppendingPathComponent:@"wxsettings.plist"];
    NSDictionary *original = [NSDictionary dictionaryWithContentsOfFile:path];
    NSMutableArray *tiers = [NSMutableArray array];
    for (NSUInteger index = 0; index < 10; index++) {
        [tiers addObject:@{@"min":@(index * 100), @"name":[NSString stringWithFormat:@"定制档%lu", (unsigned long)index],
            @"benefit":@"自定义福利", @"upgradeBenefit":@"升级福利", @"monthlyBenefit":@"每月福利"}];
    }
    [self check:[settings saveMemberLevels:tiers] message:@"Unable to save ten custom tiers"];
    NSDictionary *saved = [NSDictionary dictionaryWithContentsOfFile:path];
    NSMutableDictionary *afterUpgrade = [saved mutableCopy];
    [afterUpgrade removeObjectForKey:@"levels"];
    [self check:[afterUpgrade writeToFile:path atomically:YES] message:@"Unable to simulate settings replacement"];
    WXSettings *reopened = [WXSettings new];
    NSDictionary *repaired = [NSDictionary dictionaryWithContentsOfFile:path];
    [self check:[reopened.levels isEqualToArray:tiers] && [repaired[@"levels"] isEqualToArray:tiers] &&
        [repaired[@"prefix"] isEqual:original[@"prefix"]] message:@"Custom tiers or unrelated settings were lost during reload"];
    afterUpgrade[@"levels"] = kWXDefaultLevels;
    [self check:[afterUpgrade writeToFile:path atomically:YES] message:@"Unable to simulate the default tier replacement"];
    WXSettings *defaultReplacement = [WXSettings new];
    [self check:[defaultReplacement.levels isEqualToArray:tiers] &&
        [[NSDictionary dictionaryWithContentsOfFile:path][@"levels"] isEqual:tiers]
        message:@"A default tier template overrode the ten saved custom tiers"];

    NSMutableDictionary *legacy = [saved mutableCopy];
    legacy[@"schemaVersion"] = @5;
    legacy[@"memberLinkTemplate"] = @"定制会员文案 {专属短链}";
    legacy[@"noticeTemplate"] = @"定制采购 {本次米数}";
    legacy[@"showRankInNotice"] = @YES;
    legacy[@"autoSyncIntervalMinutes"] = @0;
    [self check:[legacy writeToFile:path atomically:YES] message:@"Could not stage old settings"];
    WXSettings *migrated = [WXSettings new];
    [self check:[migrated.noticeTemplate isEqual:legacy[@"noticeTemplate"]] &&
        migrated.showRankInNotice && migrated.autoSyncIntervalMinutes == 0 &&
        [NSFileManager.defaultManager removeItemAtPath:path error:nil] message:@"Upgrade replaced custom notice or switches"];
    WXSettings *recovered = [WXSettings new];
    [self check:[recovered.memberLinkTemplate isEqual:legacy[@"memberLinkTemplate"]] &&
        [recovered.levels isEqual:tiers] && recovered.showRankInNotice &&
        [recovered.noticeTemplate isEqual:legacy[@"noticeTemplate"]] &&
        [[NSDictionary dictionaryWithContentsOfFile:path][@"memberLinkTemplate"] isEqual:legacy[@"memberLinkTemplate"]]
        message:@"Recovery copy lost settings or member link text"];
    NSMutableDictionary *partialSettings = [[NSDictionary dictionaryWithContentsOfFile:path] mutableCopy];
    [partialSettings removeObjectForKey:@"memberLinkTemplate"];
    [partialSettings writeToFile:path atomically:YES];
    WXSettings *missingLink = [WXSettings new];
    [self check:[missingLink.memberLinkTemplate isEqual:legacy[@"memberLinkTemplate"]]
        message:@"A partial rewrite removed the custom member template"];
    partialSettings[@"levels"] = kWXDefaultLevels;
    [partialSettings writeToFile:path atomically:YES];
    [missingLink loadImportedSettings];
    [self check:![missingLink.levels isEqual:tiers] &&
        ![missingLink.memberLinkTemplate isEqual:legacy[@"memberLinkTemplate"]]
        message:@"Old local recovery data overrode an explicit backup import"];
    [self check:[settings saveMemberLevels:tiers] message:@"Could not restore original settings after recovery test"];
    NSString *copyPath = WXRecoveryCopyPath(path);
    NSData *unreadable = [@"not a plist" dataUsingEncoding:NSUTF8StringEncoding];
    BOOL staged = [unreadable writeToFile:path atomically:YES] && [unreadable writeToFile:copyPath atomically:YES];
    WXSettings *blocked = [WXSettings new];
    [self check:staged && ![blocked save] && [[NSData dataWithContentsOfFile:path] isEqual:unreadable]
        message:@"Unreadable settings were silently overwritten with defaults"];
    [self check:[saved writeToFile:path atomically:YES] && [settings save] message:@"Could not restore settings fixture"];

    NSDictionary *ownBefore = [WXRepCommon readOwnStore];
    NSString *contact = @"fixture-upgrade-follow";
    [self check:[WXRepCommon markFollowed:contact note:@"升级前回访" name:@"测试"] &&
        [NSFileManager.defaultManager removeItemAtPath:WXRepCommon.followupPath error:nil]
        message:@"Could not stage missing follow-up file"];
    [WXRepCommon invalidateCaches];
    [self check:[WXRepCommon isFollowedToday:contact] &&
        [[WXRepCommon latestFollowUpForWxid:contact][@"note"] isEqual:@"升级前回访"]
        message:@"Reload lost followed status or notes"];
    NSMutableDictionary *partial = [WXRepCommon readOwnStore];
    [partial removeObjectForKey:@"followed"];
    [partial writeToFile:WXRepCommon.followupPath atomically:YES];
    [WXRepCommon invalidateCaches];
    [self check:[WXRepCommon isFollowedToday:contact] && [WXRepCommon writeOwnStore:ownBefore]
        message:@"Could not rebuild follow-up cooldown from history"];
    [WXRepurchaseEngine invalidate];
}

- (void)verifyFreightNotices:(WXSettings *)settings customer:(NSString *)customer {
    BOOL oldBalance = settings.showFreightBalanceInNotice;
    BOOL oldExpiry = settings.showFreightExpiryInNotice;
    NSDictionary *oldTemplates = settings.memberNoticeTemplates;
    NSDate *now = NSDate.date;
    NSDate *expiry = [now dateByAddingTimeInterval:86400 * 2];
    NSString *previewCustomer = NSUUID.UUID.UUIDString;
    NSDictionary *grant = [[WXFreightStore shared] apply:@"grant" cents:500 customer:previewCustomer expiresAt:expiry
        source:@"test" note:nil operation:NSUUID.UUID.UUIDString batch:nil at:now];
    NSString *draft = [settings freightNoticeForEntry:grant[@"entry"] customer:customer];
    [self check:[draft containsString:@"本次补贴：5.00 元"] && [draft containsString:@"有效期限："]
        message:@"Freight grant draft was missing the recorded amount or expiry"];
    [[WXPointsStore sharedStore] setMemberShortLink:@"https://zyibo.cn/abU" forWxid:previewCustomer];
    settings.memberNoticeTemplates = @{WXMemberPurchaseKind:[WXSettings refreshedPurchaseNoticeTemplate]};
    settings.showFreightBalanceInNotice = YES;
    settings.showFreightExpiryInNotice = NO;
    NSString *balanceOnly = [settings renderNoticeForWxid:previewCustomer delta:100 meters:100 note:nil isAdd:YES];
    settings.showFreightBalanceInNotice = NO;
    settings.showFreightExpiryInNotice = YES;
    NSString *dateOnly = [settings renderNoticeForWxid:previewCustomer delta:100 meters:100 note:nil isAdd:YES];
    [self check:[[WXSettings refreshedPurchaseNoticeTemplate] containsString:@"{自定义内容}"] &&
        [balanceOnly containsString:@"运费补贴：5.00 元"] && ![balanceOnly containsString:@"有效期限："] &&
        ![dateOnly containsString:@"运费补贴："] && [dateOnly containsString:@"到期 5.00 元"] &&
        [balanceOnly containsString:@"可用积分："] && [dateOnly containsString:@"会员商城：https://zyibo.cn/abU"]
        message:@"Purchase notices did not respect independent freight fields"];
    [[WXPointsStore sharedStore] setMemberShortLink:nil forWxid:previewCustomer];
    NSString *noLinkRefreshed = [settings renderNoticeForWxid:previewCustomer delta:100 meters:100 note:nil isAdd:YES];
    [self check:![noLinkRefreshed containsString:@"会员商城："]
        message:@"Refreshed purchase notice should omit member link line when short link is missing"];
    settings.memberNoticeTemplates = oldTemplates;
    settings.showFreightBalanceInNotice = oldBalance;
    settings.showFreightExpiryInNotice = oldExpiry;
}

- (void)verifyFreightAccount {
    WXFreightStore *freight = WXFreightStore.shared;
    NSString *customer = NSUUID.UUID.UUIDString;
    NSDate *now = [NSDate dateWithTimeIntervalSince1970:1800000000];
    NSDate *expiry = [now dateByAddingTimeInterval:3600];
    [self check:[WXFreightStore centsFromAmount:@"5.05"] == 505 &&
        [WXFreightStore centsFromAmount:@"5.005"] == 0 message:@"Freight amount lost cent precision"];
    NSDictionary *grant = [freight apply:@"grant" cents:500 customer:customer expiresAt:expiry source:@"test"
        note:nil operation:customer batch:nil at:now];
    NSDictionary *repeat = [freight apply:@"grant" cents:500 customer:customer expiresAt:expiry source:@"test"
        note:nil operation:customer batch:nil at:now];
    [self check:grant[@"entry"] && [repeat[@"duplicate"] boolValue] message:@"Freight grant was not idempotent"];
    [freight apply:@"restore" cents:300 customer:customer expiresAt:nil source:@"test"
        note:nil operation:NSUUID.UUID.UUIDString batch:nil at:now];
    [freight apply:@"debit" cents:200 customer:customer expiresAt:nil source:@"test"
        note:nil operation:NSUUID.UUID.UUIDString batch:nil at:now];
    NSDictionary *account = [freight summaryForCustomer:customer at:now];
    [self check:[account[@"balance"] integerValue] == 600 && [account[@"expiring"] integerValue] == 300
        message:@"Freight debit did not consume the expiring lot first"];
    [self check:[[WXFreightStore expirationSummaryForAccount:account] hasSuffix:@"到期 3.00 元"]
        message:@"Freight expiry must show the amount of the expiring lot, not the full balance"];
    NSDictionary *failure = [freight apply:@"debit" cents:601 customer:customer expiresAt:nil source:@"test"
        note:nil operation:NSUUID.UUID.UUIDString batch:nil at:now];
    [self check:failure[@"error"] != nil message:@"Freight allowed overspending"];
    NSDictionary *afterExpiry = [freight summaryForCustomer:customer at:expiry];
    NSDictionary *again = [freight summaryForCustomer:customer at:expiry];
    [self check:[afterExpiry[@"balance"] integerValue] == 300 && [afterExpiry[@"expired"] integerValue] == 300 &&
        [afterExpiry[@"ledger"] count] == 4 && [again[@"ledger"] count] == 4
        message:@"Freight expiration is missing or repeated"];
    NSString *second = NSUUID.UUID.UUIDString;
    NSString *batch = NSUUID.UUID.UUIDString;
    NSArray *customers = @[customer, second, customer];
    NSDictionary *firstGrant = [freight grantBatch:batch customers:customers cents:500 expiresAt:nil note:@"测试批次" at:expiry];
    NSDictionary *retried = [freight grantBatch:batch customers:customers cents:500 expiresAt:nil note:@"测试批次" at:expiry];
    [self check:[firstGrant[@"success"] integerValue] == 2 && [firstGrant[@"skipped"] integerValue] == 1 &&
        [firstGrant[@"total"] integerValue] == 1000 && [firstGrant isEqual:retried] &&
        [[[freight summaryForCustomer:customer at:expiry] objectForKey:@"balance"] integerValue] == 800 &&
        [[[freight summaryForCustomer:second at:expiry] objectForKey:@"balance"] integerValue] == 500
        message:@"Batch grant did not deduplicate customers or preserve balances after retry"];
    UITableViewController *management = [(UITableViewController *)[NSClassFromString(@"WXFreightSettingsVC") alloc]
        initWithStyle:UITableViewStyleInsetGrouped];
    [management loadViewIfNeeded];
    NSDictionary *dupHit = [freight sameDayDuplicateBatchForKind:@"grant" customers:@[second, customer] cents:500 at:expiry];
    NSDictionary *dupDiffAmt = [freight sameDayDuplicateBatchForKind:@"grant" customers:@[customer, second] cents:600 at:expiry];
    NSDictionary *dupDiffKind = [freight sameDayDuplicateBatchForKind:@"debit" customers:@[customer, second] cents:500 at:expiry];
    [self check:dupHit != nil && dupDiffAmt == nil && dupDiffKind == nil
        message:@"Same-day duplicate batch detector failed to match exact kind/set/amount"];

    NSString *zeroCust = NSUUID.UUID.UUIDString;
    NSDictionary *debitPreview = [freight previewDebitBatchForCustomers:@[customer, second, zeroCust] cents:600 at:expiry];
    [self check:[debitPreview[@"effectiveCount"] unsignedIntegerValue] == 2 &&
        [debitPreview[@"partialCount"] unsignedIntegerValue] == 1 &&
        [debitPreview[@"zeroCount"] unsignedIntegerValue] == 1 &&
        [debitPreview[@"actualTotal"] integerValue] == 1100
        message:@"Batch debit preview miscalculated partial/zero balances"];
    NSDictionary *debitRes = [freight debitBatch:NSUUID.UUID.UUIDString customers:@[customer, second, zeroCust]
        cents:600 note:@"测试批量扣除" at:expiry];
    [self check:[debitRes[@"success"] integerValue] == 2 && [debitRes[@"total"] integerValue] == 1100 &&
        [[[freight summaryForCustomer:customer at:expiry] objectForKey:@"balance"] integerValue] == 200 &&
        [[[freight summaryForCustomer:second at:expiry] objectForKey:@"balance"] integerValue] == 0
        message:@"Batch debit did not cap at available balance or skip zero-balance customers"];
    [self check:[freight sameDayDuplicateBatchForKind:@"debit" customers:@[zeroCust, customer, second] cents:600 at:expiry] != nil
        message:@"Same-day duplicate batch detector missed debit batch"];

    NSString *mergeTarget = NSUUID.UUID.UUIDString;
    [self check:[freight mergeCustomer:customer intoCustomer:mergeTarget] &&
        [[[freight summaryForCustomer:mergeTarget at:expiry] objectForKey:@"balance"] integerValue] == 200 &&
        [[[freight summaryForCustomer:customer at:expiry] objectForKey:@"balance"] integerValue] == 0
        message:@"Freight account merge did not transfer balance to target customer"];

    [self check:[freight recentBatches].count >= 2
        message:@"Freight store recentBatches did not retain grant and debit batches"];

    // R6: 一键全量打包备份 (.wxbackup) 导出与导入还原回归
    NSError *bkErr = nil;
    WXPointsStore *ps = [WXPointsStore sharedStore];
    NSString *password = @"fixture-only-backup-password";
    NSString *pkgPath = [ps exportFullBackupPackageWithPassword:password error:&bkErr];
    [self check:pkgPath.length > 0 && !bkErr && [pkgPath hasSuffix:@".wxbackup"]
        message:[NSString stringWithFormat:@"Full backup package export failed: %@", bkErr.localizedDescription]];
    if (pkgPath.length) {
        NSURL *url = [NSURL fileURLWithPath:pkgPath];
        NSData *package = [NSData dataWithContentsOfURL:url];
        id plaintext = package.length ? [NSPropertyListSerialization propertyListWithData:package options:0 format:NULL error:nil] : nil;
        [self check:package.length > 64 && !plaintext message:@"Full backup was readable as plaintext"];
        [self check:![ps importFullBackupPackageFromURL:url password:@"incorrect" error:nil]
            message:@"Imported encrypted backup with the wrong password"];
        BOOL imported = [ps importFullBackupPackageFromURL:url password:password error:&bkErr];
        [self check:imported && !bkErr
            message:[NSString stringWithFormat:@"Full backup package import failed: %@", bkErr.localizedDescription]];
        [[NSFileManager defaultManager] removeItemAtPath:pkgPath.stringByDeletingLastPathComponent error:NULL];
    }

    // R5: WXPointsRecord.stamp 字段与聚焦搜索客户列表入口回归
    WXPointsRecord *anyRec = [ps recordsForWxid:@"fixture-member-center" limit:1].firstObject;
    [self check:!anyRec || anyRec.stamp > 0 message:@"WXPointsRecord.stamp was not populated"];
    UIViewController *searchList = [WXSettingsVC customerListPageFocusingSearch:YES];
    [self check:searchList != nil message:@"customerListPageFocusingSearch: returned nil"];

    UITableViewCell *all = [management.tableView.dataSource tableView:management.tableView
        cellForRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:0]];
    [self check:[all.accessibilityIdentifier isEqualToString:@"freight-grant-all"]
        message:@"The bulk grant entry was missing from freight management"];
}

- (void)verifyReturnWeekWithSettings:(WXSettings *)settings store:(WXPointsStore *)store {
    NSDateFormatter *day = [NSDateFormatter new];
    day.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    day.timeZone = [NSTimeZone timeZoneWithName:@"Asia/Shanghai"];
    day.dateFormat = @"yyyy-MM-dd";
    NSDate *lastWeek = [[NSDate date] dateByAddingTimeInterval:-7 * 86400];
    NSString *command = [NSString stringWithFormat:@"#退货5 %@", [day stringFromDate:lastWeek]];
    NSDictionary *returned = WXParseAccountingCommand(command, settings, NULL);
    NSString *wxid = @"fixture-actual-return-week";
    [store setAlias:@"秦测试" forWxid:wxid];
    NSDictionary *purchase = WXParseAccountingCommand(@"#下单25米", settings, NULL);
    BOOL saved = [store addDelta:[purchase[@"delta"] integerValue] meters:[purchase[@"meters"] integerValue]
        forWxid:wxid note:purchase[@"note"] raw:@"fixture-week-purchase" kind:purchase[@"kind"] error:NULL] &&
        [store addDelta:-5 meters:-5 forWxid:wxid note:returned[@"note"] raw:command kind:returned[@"kind"]
            effectiveDate:returned[@"effectiveDate"] error:NULL];
    NSArray *rows = [store weeklyRankingForDate:[NSDate date] error:NULL][@"rows"];
    NSDictionary *row = [[rows filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"name == %@", @"秦**"]] firstObject];
    [self check:saved && returned[@"effectiveDate"] && [row[@"meters"] integerValue] == 25 &&
        [store metersForWxid:wxid] == 20 && !WXParseAccountingCommand(@"#退货5米 2099-02-01", settings, NULL)
        message:@"Backdated return did not use its actual week"];
}

- (void)verifyFailedSaveFor:(NSString *)customer store:(WXPointsStore *)store {
    NSFileManager *files = [NSFileManager defaultManager];
    NSString *path = [[store dataDirectory] stringByAppendingPathComponent:@"wxpoints_data.plist"];
    NSString *backup = [path stringByAppendingString:@".fixture"];
    if (![files moveItemAtPath:path toPath:backup error:nil]) {
        [self check:NO message:@"Could not prepare failed-save fixture"];
        return;
    }
    BOOL blocked = [files createDirectoryAtPath:path withIntermediateDirectories:NO attributes:nil error:nil];
    if (blocked) {
        BOOL accepted = [store addDelta:7 meters:7 forWxid:customer note:@"fixture" raw:@"fixture-failure"];
        [self check:!accepted && [store pointsForWxid:customer] == 90 && [store metersForWxid:customer] == 110
            message:@"Failed ledger write did not roll back"];
        [files removeItemAtPath:path error:nil];
    }
    [self check:blocked && [files moveItemAtPath:backup toPath:path error:nil]
        message:@"Could not restore failed-save fixture"];
}

- (void)checkFollowUpAndExportFor:(NSString *)customer name:(NSString *)name store:(WXPointsStore *)store {
    NSArray<WXRepCustomer *> *customers = [WXRepurchaseEngine allCustomers];
    WXRepCustomer *entry = nil;
    for (WXRepCustomer *item in customers) if ([item.wxid isEqualToString:customer]) entry = item;
    [self check:entry && entry.meters == 110 && entry.points == 90 && entry.purchaseCount == 1
        message:@"Follow-up did not read the saved member ledger"];
    [self check:[WXRepurchaseEngine snapshot] == [WXRepurchaseEngine snapshot]
        message:@"Unchanged data did not reuse the follow-up snapshot"];

    NSDate *tomorrow = [[NSCalendar currentCalendar] dateByAddingUnit:NSCalendarUnitDay value:1
        toDate:[NSDate date] options:0];
    [self check:[WXRepCommon scheduleFollowUpForWxid:customer on:tomorrow] &&
        [WXRepCommon scheduledFollowUpDayForWxid:customer].length && [WXRepurchaseEngine todayList].count == 0
        message:@"Scheduled follow-up did not wait until the selected day"];
    NSMutableDictionary *fixture = [WXRepCommon readOwnStore];
    fixture[@"nextFollowUp"] = @{customer:[WXRepCommon todayKey]};
    [WXRepCommon writeOwnStore:fixture];
    [self check:[[WXRepurchaseEngine todayList].firstObject.wxid isEqualToString:customer]
        message:@"Due scheduled follow-up did not return to the queue"];
    [self check:[WXRepCommon markFollowed:customer note:@"联测回访" name:name]
        message:@"Follow-up write failed"];
    [self check:[WXRepCommon isFollowedToday:customer] && [WXRepCommon followHistory].count == 1
        message:@"Follow-up history was not saved"];
    [self check:[WXRepCommon saveFollowUpForWxid:customer name:name result:@"等客户回复" note:@"等新规格"
            nextDate:tomorrow] && [[[WXRepCommon latestFollowUpForWxid:customer] objectForKey:@"result"] isEqualToString:@"等客户回复"]
        && [WXRepCommon followHistory].count == 2
        message:@"Editing follow-up did not preserve history or save the new appointment"];

    NSError *error = nil;
    NSString *shippingAddress = @"浙江省绍兴市柯桥区测试路";
    [self check:[[WXPointsStore shippingProvinceFromAddress:shippingAddress] isEqualToString:@"浙江"] &&
        [[WXPointsStore shippingProvinceFromAddress:@"中国浙江省绍兴市"] isEqualToString:@"浙江"] &&
        [[WXPointsStore shippingProvinceFromAddress:@"广西壮族自治区南宁市"] isEqualToString:@"广西"] &&
        ![WXPointsStore shippingProvinceFromAddress:@"柯桥区测试路"].length &&
        [store updateShipping:@{@"address":shippingAddress, @"recipient":@"测试收货人", @"phone":@"13800000000",
            @"province":@"浙江省", @"method":@"物流"} forWxid:customer] &&
        [store updateShipping:@{@"express":@"测试快递"} forWxid:customer] &&
        [store updateShipping:@{@"logistics":@"测试物流"} forWxid:customer] &&
        [[store shippingForWxid:customer][@"express"] isEqualToString:@"测试快递"] &&
        [[store shippingForWxid:customer][@"logistics"] isEqualToString:@"测试物流"] &&
        [[[store shippingForWxid:customer] objectForKey:@"method"] isEqualToString:@"物流"]
        message:@"Shipping details or province recognition failed"];
    NSString *path = [store exportWeeklyRankingCSVPathForDate:[NSDate date] error:&error];
    NSString *csv = path ? [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:&error] : nil;
    [self check:!error && [csv containsString:@",陈**,110,浙江"] && ![csv containsString:name] &&
        ![csv containsString:customer] && ![csv containsString:shippingAddress] &&
        ![csv containsString:@"13800000000"] && ![csv containsString:@"测试收货人"]
        message:@"Weekly export did not mask the customer or include net meters"];

    NSString *newId = @"fixture-member-merged";
    [store setAlias:name forWxid:newId];
    [self check:[WXRepCommon scheduleFollowUpForWxid:customer on:tomorrow] &&
        [store mergeWxid:customer intoWxid:newId] && [[store resolvedWxidForWxid:customer] isEqualToString:newId] &&
        [[[store shippingForWxid:newId] objectForKey:@"province"] isEqualToString:@"浙江"]
        message:@"Ledger merge did not retain the canonical customer"];
    dispatch_async(dispatch_get_main_queue(), ^{
        [self check:[WXRepCommon isFollowedToday:newId] &&
            [[WXRepCommon followHistory].firstObject[@"wxid"] isEqualToString:newId] &&
            [WXRepCommon scheduledFollowUpDayForWxid:newId].length && [store metersForWxid:newId] == 110
            message:@"Customer merge did not carry follow-up state and history"];
        [self verifyNavigationForCustomer:newId];
    });
}

- (void)verifyNavigationForCustomer:(NSString *)customer {
    [self recordStage:@"Customer navigation and ledger layout"];
    UINavigationController *navigation = (UINavigationController *)self.window.rootViewController;
    WXMemberWorkbenchVC *home = (WXMemberWorkbenchVC *)navigation.topViewController;
    [home.view layoutIfNeeded];
    [self check:[home.title isEqualToString:@"会员工作台"] && CGRectGetWidth(home.view.bounds) > 0
        message:@"Member home did not lay out"];
    [self savePreview:@"14-workbench"];
    self.window.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    [self.window layoutIfNeeded];
    [self savePreview:@"14-workbench-dark"];
    self.window.overrideUserInterfaceStyle = UIUserInterfaceStyleUnspecified;
    [self.window layoutIfNeeded];
    UIControl *followUp = FollowUpControlInView(home.view);
    [self check:followUp && CGRectGetHeight(followUp.bounds) >= 44
        message:@"The follow-up row did not reach the mobile touch target"];
    [followUp sendActionsForControlEvents:UIControlEventTouchUpInside];
    [self check:[navigation.topViewController isKindOfClass:[WXRepurchaseMainVC class]]
        message:@"Follow-up did not open from the member navigation stack"];

    void (^finishNavigation)(void) = ^{
        [self savePreview:@"04-repurchase-queue"];
        UIView *queueView = navigation.topViewController.view;
        UISegmentedControl *tabs = (UISegmentedControl *)FirstViewOfClass(queueView, UISegmentedControl.class);
        [UIView performWithoutAnimation:^{
            tabs.selectedSegmentIndex = 3;
            [tabs sendActionsForControlEvents:UIControlEventValueChanged];
            [queueView layoutIfNeeded];
        }];
        [self check:CountIdentifier(queueView, @"repurchase-customer-status") >= 1
            message:@"Repurchase list did not display the customer status"];
        [self savePreview:@"12-repurchase-customer-list"];
        [navigation popToRootViewControllerAnimated:NO];
        [self check:navigation.topViewController == home
            message:@"Back navigation did not return to the member home"];
        dispatch_async(dispatch_get_main_queue(), ^{
            UIViewController *customersPage = [WXSettingsVC managementPageForCustomers:YES];
            [navigation pushViewController:customersPage animated:NO];
            [customersPage loadViewIfNeeded];
            UIBarButtonItem *groupButton = customersPage.navigationItem.rightBarButtonItem;
            [self check:[groupButton.title isEqualToString:@"按等级"] message:@"Customer ledger did not expose tier groups"];
            [UIView performWithoutAnimation:^{
                [UIApplication.sharedApplication sendAction:groupButton.action to:groupButton.target from:groupButton forEvent:nil];
            }];
            UITableViewController *groups = (UITableViewController *)navigation.topViewController;
            [groups loadViewIfNeeded];
            BOOL grouped = [groups.title isEqualToString:@"按会员等级查看"] &&
                groups.tableView.numberOfSections == [WXSettings shared].levels.count;
            [self check:grouped message:[NSString stringWithFormat:@"Tier groups did not reflect current member levels (top=%@ title=%@ sections=%ld levels=%ld)",
                NSStringFromClass([groups class]), groups.title, (long)groups.tableView.numberOfSections, (long)[WXSettings shared].levels.count]];
            if (grouped) {
                // v0.20.1：默认折叠，点第 0 行展开后显示「本月福利通知」
                NSIndexPath *headerPath = [NSIndexPath indexPathForRow:0 inSection:0];
                [groups tableView:groups.tableView didSelectRowAtIndexPath:headerPath];
                NSIndexPath *benefitPath = [NSIndexPath indexPathForRow:1 inSection:0];
                UITableViewCell *benefitRow = [groups.tableView.dataSource tableView:groups.tableView cellForRowAtIndexPath:benefitPath];
                [self check:[benefitRow.textLabel.text isEqualToString:@"本月福利通知"]
                    message:@"Tier groups did not expose the monthly benefits notice after expanding"];
            }
            [navigation popToRootViewControllerAnimated:NO];
            WXMemberCustomerVC *detail = [[WXMemberCustomerVC alloc] initWithWxid:customer];
            [navigation pushViewController:detail animated:NO];
            [detail loadViewIfNeeded];
            [detail.tableView layoutIfNeeded];
            UITableView *detailTable = detail.tableView;
            NSArray<NSString *> *expectedSections = @[@"收货与偏好", @"会员账本与流水", @"跟进历史", @"运费补贴账户", @"历史订单"];
            NSMutableArray<NSString *> *sectionTitles = [NSMutableArray array];
            for (NSInteger section = 0; section < detailTable.numberOfSections; section++) {
                NSString *title = [detailTable.dataSource tableView:detailTable titleForHeaderInSection:section];
                [sectionTitles addObject:title ?: @""];
            }
            [self check:navigation.topViewController == detail && [detail.title isEqualToString:@"陈测试"] &&
                [sectionTitles isEqualToArray:expectedSections]
                message:[NSString stringWithFormat:@"Customer detail sections did not match: %@", sectionTitles]];

            NSInteger historySection = [sectionTitles indexOfObject:@"历史订单"];
            NSIndexPath *historyRow = historySection != NSNotFound && [detailTable numberOfRowsInSection:historySection] > 0
                ? [NSIndexPath indexPathForRow:0 inSection:historySection] : nil;
            UITableViewCell *historyCell = historyRow ? [detailTable.dataSource tableView:detailTable cellForRowAtIndexPath:historyRow] : nil;
            BOOL hasHistoryLink = [historyCell.accessibilityIdentifier isEqualToString:@"customer-sales-orders"];
            [self check:hasHistoryLink message:@"Customer detail did not expose the history orders link"];
            if (hasHistoryLink) [self auditCustomerOrdersRouteFor:customer row:historyRow];
            NSIndexPath *freightRow = [NSIndexPath indexPathForRow:0 inSection:3];
            UITableViewCell *freightBalance = [detail.tableView.dataSource tableView:detail.tableView cellForRowAtIndexPath:freightRow];
            [self check:([freightBalance.accessibilityLabel isEqualToString:@"运费补贴余额 0.00 元"] ||
                         [freightBalance.textLabel.text isEqualToString:@"运费补贴余额 0.00 元"])
                message:@"Customer detail did not display the local zero freight balance"];
            NSMutableArray<UILabel *> *customerLabels = [NSMutableArray array];
            CollectLabelsInView(detail.tableView.tableHeaderView, customerLabels);
            BOOL hasCloudRank = NO, hasLocalTotalRank = NO, hasFreightBalance = NO, hasFreightExpiry = NO;
            for (UILabel *label in customerLabels) {
                if ([label.accessibilityIdentifier isEqualToString:@"customer-cloud-month-rank"]) hasCloudRank = YES;
                if ([label.text hasPrefix:@"总榜第"]) hasLocalTotalRank = YES;
                if ([label.accessibilityIdentifier isEqualToString:@"customer-header-freight-balance"]) {
                    hasFreightBalance = [label.text isEqualToString:@"0.00 元"];
                }
                if ([label.accessibilityIdentifier isEqualToString:@"customer-header-freight-expiry"]) {
                    hasFreightExpiry = [label.text isEqualToString:@"有效期限：暂无可用补贴"];
                }
            }
            [self check:hasCloudRank && !hasLocalTotalRank
                message:@"Customer detail must use the cloud month rank badge without falling back to the local lifetime rank"];
            [self check:hasFreightBalance message:@"The green customer card did not display the freight balance"];
            [self check:hasFreightExpiry message:@"The green customer card did not display the freight expiry"];
            [self savePreview:@"05-member-ledger"];
            self.window.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
            [self.window layoutIfNeeded];
            [self savePreview:@"15-member-ledger-dark"];
            self.window.overrideUserInterfaceStyle = UIUserInterfaceStyleUnspecified;
            UIPasteboard.generalPasteboard.string = @"拿货 #加10";
            [UIView performWithoutAnimation:^{
                // v0.20.1：收货与发货精简为 3 行（快递/物流/收货信息），点第 2 行进入收货表单
                [detail tableView:detail.tableView didSelectRowAtIndexPath:[NSIndexPath indexPathForRow:2 inSection:0]];
                [navigation.view layoutIfNeeded];
            }];
            UIViewController *form = navigation.topViewController;
            [form loadViewIfNeeded];
            UITextView *source = (UITextView *)FirstViewOfClass(form.view, UITextView.class);
            NSArray *fields = [form valueForKey:@"fields"];
            [self check:source && !source.text.length && fields.count == 4
                message:@"Address input did not start empty"];
            NSString *beforeAddr = [fields[3] text] ?: @"";
            source.text = @"拿货 #加10\n兑换 #兑换10";
            [source.delegate textViewDidChange:source];
            [self check:[[fields[3] text] isEqualToString:beforeAddr] message:@"Command text was accepted as an address"];
            // 先测“地址 + 手机号 + 姓名”新格式（顺丰粘贴场景）
            source.text = @"浙江省嘉兴市海宁市长安镇工业园区创业路258号7号楼2楼15167365130杨兵";
            [source.delegate textViewDidChange:source];
            [self check:[[fields[0] text] isEqualToString:@"杨兵"] &&
                [[fields[1] text] isEqualToString:@"15167365130"] &&
                [[fields[2] text] isEqualToString:@"浙江"]
                message:@"Name-after-phone address format did not populate fields"];
            source.text = @"收货人：测试收货人\n电话：13800000000\n收货地址：浙江省绍兴市柯桥区测试路";
            [source.delegate textViewDidChange:source];
            [self check:form.navigationItem.rightBarButtonItem.enabled &&
                [[fields[0] text] isEqualToString:@"测试收货人"] && [[fields[1] text] isEqualToString:@"13800000000"] &&
                [[fields[2] text] isEqualToString:@"浙江"]
                message:@"Pasted address did not populate the editable fields"];
            [form.view layoutIfNeeded];
            [self savePreview:@"11-shipping-import"];
            [navigation popViewControllerAnimated:NO];
            NSInteger collapsedLedgerRows = [detail.tableView numberOfRowsInSection:1];
            NSIndexPath *toggleLedger = nil;
            for (NSInteger row = 0; row < collapsedLedgerRows; row++) {
                NSIndexPath *path = [NSIndexPath indexPathForRow:row inSection:1];
                UITableViewCell *cell = [detail.tableView.dataSource tableView:detail.tableView cellForRowAtIndexPath:path];
                if ([cell.accessibilityIdentifier isEqualToString:@"customer-toggle-ledger"]) { toggleLedger = path; break; }
            }
            if (toggleLedger) [detail tableView:detail.tableView didSelectRowAtIndexPath:toggleLedger];
            NSInteger expandedLedgerRows = [detail.tableView numberOfRowsInSection:1];
            [self check:toggleLedger && expandedLedgerRows > collapsedLedgerRows
                message:[NSString stringWithFormat:@"Collapsible customer ledger did not expand (before=%ld after=%ld)",
                    (long)collapsedLedgerRows, (long)expandedLedgerRows]];
            if (toggleLedger) [detail tableView:detail.tableView didSelectRowAtIndexPath:toggleLedger];
            [self check:[detail.tableView numberOfRowsInSection:1] == collapsedLedgerRows
                message:@"Collapsible customer ledger did not collapse back"];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                #pragma clang diagnostic push
                #pragma clang diagnostic ignored "-Warc-performSelector-leaks"
                [detail performSelector:@selector(quickFollowUp)];
                #pragma clang diagnostic pop
                UIViewController *composer = navigation.presentedViewController;
                [self check:composer && FirstViewOfClass(composer.view, NSClassFromString(@"WXRepDetailPanel"))
                    message:[NSString stringWithFormat:@"Customer detail quickFollowUp did not open composer (presented=%@)",
                        NSStringFromClass(composer.class)]];
                [navigation dismissViewControllerAnimated:NO completion:^{
                    [self exerciseRepeatedUpdatesForCustomer:customer];
                }];
            });
        });
    };
    id<UIViewControllerTransitionCoordinator> transition = navigation.transitionCoordinator;
    BOOL waiting = [transition animateAlongsideTransition:nil
        completion:^(id<UIViewControllerTransitionCoordinatorContext> context) {
            dispatch_async(dispatch_get_main_queue(), finishNavigation);
        }];
    if (!waiting) dispatch_async(dispatch_get_main_queue(), finishNavigation);
}

- (void)exerciseRepeatedUpdatesForCustomer:(NSString *)customer {
    WXPointsStore *store = [WXPointsStore sharedStore];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        BOOL accepted = YES;
        for (NSInteger index = 0; index < 75; index++) {
            if (![store addDelta:1 meters:0 forWxid:customer note:@"连续操作联测" raw:@"fixture-repeat"]) {
                accepted = NO;
                break;
            }
        }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.7 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            WXRepCustomer *current = [WXRepurchaseEngine customerForWxid:customer];
            [self check:accepted && current.points == 165 && current.meters == 110
                message:@"Repeated changes did not reach the active customer screen"];
            [self check:[WXRepCommon ballEnabled] message:@"Floating ball should be enabled by default"];
            [self verifyDraftAndSettingsFor:customer];
        });
    });
}

- (void)verifyDraftAndSettingsFor:(NSString *)customer {
    [self recordStage:@"Follow-up composer and settings previews"];
    UINavigationController *navigation = (UINavigationController *)self.window.rootViewController;
    UIViewController *page = navigation.topViewController;
    BaseMsgContentViewController *fakeChat = [BaseMsgContentViewController new];
    fakeChat.contact = [SmokeChatContact new];
    fakeChat.contact.userName = @"fixture-notice-customer-a";
    self.window.rootViewController = fakeChat;
    [self.window layoutIfNeeded];
    UITextView *input = [[UITextView alloc] initWithFrame:CGRectMake(12, 100, 220, 56)];
    [fakeChat.view addSubview:input];
    NSString *command = @"#下单100米";
    input.text = command;
    WXNoticeComposerContext *context = [WXNoticeComposerContext captureInController:fakeChat command:command allowEmpty:NO];
    input.text = @"";
    [self check:[context replaceWithText:@"本次增加 100 积分" inController:fakeChat allowEmpty:YES]
        message:@"The notice did not fill the original composer after clearing"];
    input.text = @"我接下来要写的话";
    [self check:![context replaceWithText:@"通知" inController:fakeChat allowEmpty:YES] &&
        [input.text isEqualToString:@"我接下来要写的话"] message:@"Notice replaced the operator's new draft"];
    input.text = @"";
    [self check:![context replaceWithText:@"通知" inController:page allowEmpty:YES] && !input.text.length
        message:@"Notice was applied outside the captured chat controller"];
    fakeChat.contact.userName = @"fixture-notice-customer-b";
    [self check:![context replaceWithText:@"通知" inController:fakeChat allowEmpty:YES] && !input.text.length
        message:@"Notice was applied after the chat controller switched customers"];
    [input resignFirstResponder];
    self.window.rootViewController = navigation;

    [self previewSettingsPages:@[(UITableViewController *)[WXSettingsVC managementPageForCustomers:NO],
        (UITableViewController *)[WXRepurchaseSettingsVC settingsHome]]
        index:0 restoring:navigation customer:customer];
}

- (void)previewSettingsPages:(NSArray<UITableViewController *> *)pages index:(NSUInteger)index
                    restoring:(UINavigationController *)navigation customer:(NSString *)customer {
    if (index == pages.count) {
        self.window.rootViewController = navigation;
        [[WXPointsStore sharedStore] setAlias:@"陈测试 · 柯桥纺织面料客户" forWxid:customer];
        [[WXPointsStore sharedStore] flush];
        [WXRepurchaseEngine invalidate];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            UIViewController *page = navigation.topViewController;
            [WXRepurchaseRouter openComposerForWxid:customer from:page];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                UIViewController *host = page.presentedViewController;
                [self check:host && CountIdentifier(host.view, @"follow-up-draft") == 1 &&
                    CountIdentifier(host.view, @"follow-up-ai-action") == 1 &&
                    CountIdentifier(host.view, @"follow-up-open-chat") == 1 &&
                    CountIdentifier(host.view, @"follow-up-tools") == 1 &&
                    CountIdentifier(host.view, @"follow-up-complete") == 1
                    message:@"Follow-up actions or local draft did not render"];
                UIButton *aiDraft = (UIButton *)[host.view viewWithTag:8411].subviews.firstObject;
                UIButton *aiSwap = (UIButton *)[host.view viewWithTag:8502];
                UIButton *aiTools = (UIButton *)[host.view viewWithTag:8603];
                [self check:aiDraft && aiSwap && aiTools && aiSwap.enabled && aiTools.enabled
                    message:@"Web AI prompt assistant must show enabled copy and site switcher buttons"];
                UIView *aiBox = [host.view viewWithTag:8411];
                UIView *localBox = [host.view viewWithTag:8410];
                UILabel *status = (UILabel *)[host.view viewWithTag:8203];
                [self check:status && status.textAlignment == NSTextAlignmentCenter && status.layer.borderWidth > 0 &&
                    fabs(status.layer.cornerRadius - CGRectGetHeight(status.bounds) / 2) < 1
                    message:@"Follow-up status pill was not centered and fully rounded"];
                [self check:aiBox && !aiBox.hidden && CGRectGetHeight(aiBox.frame) >= 72 &&
                    fabs(CGRectGetWidth(aiBox.frame) - CGRectGetWidth(localBox.frame)) < 1 &&
                    [[aiDraft titleForState:UIControlStateNormal] containsString:@"【客户情况】"]
                    message:@"Web AI prompt box did not auto-populate the customer context prompt"];
                [self savePreview:@"03-follow-up"];
                UIView *panel = FirstViewOfClass(host.view, NSClassFromString(@"WXRepDetailPanel"));
                [panel setValue:@"老板，想问下上次拿的布料用得顺不顺？" forKey:@"aiText"];
                [panel setValue:@"AI · fixture" forKey:@"aiSource"];
                [panel performSelector:@selector(refreshTemplates)];
                [host.view layoutIfNeeded];
                [self check:CountIdentifier(host.view, @"follow-up-ai-draft") == 1 &&
                    CountIdentifier(host.view, @"follow-up-draft") == 1
                    message:@"Displaying AI text hid or replaced the local draft"];
                [self check:aiTools.enabled && aiTools.menu.children.count >= 2
                    message:@"The Web AI menu did not expose quick AI website switching"];
                [self savePreview:@"09-follow-up-two-drafts"];
                NSString *edited = @"模拟测试 · 编辑后的 AI 收藏";
                NSMutableDictionary *editedDrafts = [panel valueForKey:@"editedDrafts"];
                editedDrafts[@1] = edited;
                WXRepScene scene = [WXRepurchaseEngine sceneForCustomer:[panel valueForKey:@"customer"]];
                NSUInteger before = [WXRepCommon templatesForScene:scene].count;
                [panel adoptDraftAtIndex:1];
                [panel adoptDraftAtIndex:1];
                [self check:[[WXRepCommon templatesForScene:scene] containsObject:edited] &&
                    [WXRepCommon templatesForScene:scene].count == before + 1
                    message:@"AI favorites did not store the edited draft in the current scene with deduplication"];
                [page dismissViewControllerAnimated:NO completion:^{ [self auditWeeklyUI:navigation]; }];
            });
        });
        return;
    }
    UITableViewController *page = pages[index];
    self.window.rootViewController = [[UINavigationController alloc] initWithRootViewController:page];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UITableView *table = page.tableView;
        NSMutableArray<NSString *> *primaryTitles = [NSMutableArray array];
        if (table.numberOfSections > 0) {
            for (NSInteger row = 0; row < [table numberOfRowsInSection:0]; row++) {
                UITableViewCell *cell = [table.dataSource tableView:table
                    cellForRowAtIndexPath:[NSIndexPath indexPathForRow:row inSection:0]];
                UIListContentConfiguration *content = (UIListContentConfiguration *)cell.contentConfiguration;
                if (content.text.length) [primaryTitles addObject:content.text];
            }
        }
        BOOL groupedActions = table.numberOfSections == 2;
        if (index == 0 && groupedActions) {
            NSSet *expected = [NSSet setWithArray:@[@"客户通知", @"常用产品库", @"订单参数设置"]];
            NSString *header = [table.dataSource tableView:table titleForHeaderInSection:0];
            groupedActions = [header isEqualToString:@"基础配置"] && [expected isSubsetOfSet:[NSSet setWithArray:primaryTitles]];
        } else if (index == 1) groupedActions = groupedActions && [primaryTitles.firstObject isEqualToString:@"跟进规则"];
        [self check:groupedActions message:[NSString stringWithFormat:@"Settings home %@ grouped actions did not match: %@",
            page.title, primaryTitles]];
        [self savePreview:(index == 0 ? @"01-member-settings" : @"02-repurchase-settings")];
        [self previewSettingsPages:pages index:index + 1 restoring:navigation customer:customer];
    });
}

- (void)auditWeeklyUI:(UINavigationController *)navigation {
    [self recordStage:@"Ranking navigation and accessibility text"];
    [navigation popToRootViewControllerAnimated:NO];
    [navigation.topViewController performSelector:@selector(openShopExport)];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.7 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIViewController *page = navigation.topViewController;
        [page.view layoutIfNeeded];
        UISegmentedControl *periodSeg = (UISegmentedControl *)[page valueForKey:@"periodSegment"];
        UISegmentedControl *segment = (UISegmentedControl *)[page valueForKey:@"presets"];
        [self check:[page.title isEqualToString:@"商城榜单"] && periodSeg.numberOfSegments == 3 && segment.numberOfSegments == 3
            message:@"Could not exercise weekly/monthly/yearly ranking navigation"];
        [self check:CGRectGetWidth(segment.bounds) >= CGRectGetWidth(page.view.bounds) - 50
            message:@"The weekly picker collapsed on the phone display"];
        [self savePreview:@"06-weekly-ranking"];
        [navigation setOverrideTraitCollection:[UITraitCollection traitCollectionWithPreferredContentSizeCategory:
            UIContentSizeCategoryAccessibilityExtraLarge] forChildViewController:page];
        [page.view layoutIfNeeded];
        [self check:CGRectGetWidth(segment.bounds) >= CGRectGetWidth(page.view.bounds) - 50
            message:@"Accessibility text size collapsed the weekly picker"];
        [self savePreview:@"08-weekly-large-type"];
        [navigation setOverrideTraitCollection:nil forChildViewController:page];
        NSMutableString *audit = [NSMutableString stringWithFormat:@"Ranking screen %.1f pt; preset control %.1f pt\n",
            CGRectGetWidth(page.view.bounds), CGRectGetWidth(segment.bounds)];
        [periodSeg setSelectedSegmentIndex:1];
        [periodSeg sendActionsForControlEvents:UIControlEventValueChanged];
        [periodSeg setSelectedSegmentIndex:2];
        [periodSeg sendActionsForControlEvents:UIControlEventValueChanged];
        [periodSeg setSelectedSegmentIndex:0];
        [periodSeg sendActionsForControlEvents:UIControlEventValueChanged];
        [segment setSelectedSegmentIndex:1];
        [segment sendActionsForControlEvents:UIControlEventValueChanged];
        [segment setSelectedSegmentIndex:2];
        [segment sendActionsForControlEvents:UIControlEventValueChanged];
        UIDatePicker *picker = (UIDatePicker *)FirstViewOfClass(page.view, UIDatePicker.class);
        [self check:picker && !picker.superview.hidden message:@"Other week did not reveal the date picker"];
        [self recordStage:@"Settings routes"];
        [self auditSettingsRoutes:audit];
        [self recordStage:@"Local persistence and settings editors"];
        [self auditLocalPersistence:audit];
        [self verifyMemberLevelEditor:navigation];
        [self verifyRoleEditor:navigation];
        [audit writeToFile:[NSHomeDirectory() stringByAppendingPathComponent:@"Documents/07-audit-results.txt"]
            atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        [self verifyBallSettingsRoute:navigation];
    });
}

- (void)verifyMemberLevelEditor:(UINavigationController *)navigation {
    UIViewController *editor = [NSClassFromString(@"WXMemberLevelEditor") new];
    [editor setValue:@{@"name":@"金牌会员", @"min":@2000, @"benefit":@"全店9折 + 运费补贴",
        @"upgradeBenefit":@"1️⃣ 全场布料9折\n2️⃣ 优先排单发货\n3️⃣ 专属客服对接"} forKey:@"level"];
    [navigation pushViewController:editor animated:NO];
    [editor.view layoutIfNeeded];
    UITextView *benefit = [editor valueForKey:@"benefit"];
    UITextView *upgrade = [editor valueForKey:@"upgrade"];
    [self check:[benefit isKindOfClass:UITextView.class] && [upgrade.text containsString:@"3️⃣ 专属客服对接"] &&
        CGRectGetHeight(upgrade.bounds) >= 100 message:@"The level editor clipped or omitted the existing benefits"];
    [self savePreview:@"10-member-level-editor"];
    [navigation popViewControllerAnimated:NO];
}

- (void)waitUntil:(BOOL (^)(void))condition attempt:(NSUInteger)attempt completion:(void (^)(BOOL settled))completion {
    [self.window layoutIfNeeded];
    if (condition && condition()) {
        completion(YES);
        return;
    }
    if (attempt >= 30) {
        completion(NO);
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.10 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self waitUntil:condition attempt:attempt + 1 completion:completion];
    });
}

- (void)verifyBallSettingsRoute:(UINavigationController *)navigation {
    [self recordStage:@"Floating menu navigation"];
    [WXRepurchaseRouter install];
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center postNotificationName:WXRepBallSettingsNotification object:nil];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self waitUntil:^BOOL{
            UINavigationController *modal = (UINavigationController *)navigation.presentedViewController;
            return [modal isKindOfClass:UINavigationController.class] &&
                !modal.isBeingPresented &&
                modal.transitionCoordinator == nil &&
                navigation.transitionCoordinator == nil &&
                modal.topViewController.viewIfLoaded.window != nil;
        } attempt:0 completion:^(BOOL presentedReady) {
            UINavigationController *settings = (UINavigationController *)navigation.presentedViewController;
            [self check:[settings isKindOfClass:UINavigationController.class] &&
                [settings.topViewController.title isEqualToString:@"复购设置"] message:@"Ball settings action did not open repurchase settings"];
            [center postNotificationName:WXRepBallSettingsNotification object:nil];
            [self check:navigation.presentedViewController == settings && !settings.presentedViewController
                message:@"Repeated ball settings action opened a duplicate panel"];
            dispatch_block_t afterDismiss = ^{
                [self waitUntil:^BOOL{
                    return navigation.presentedViewController == nil &&
                        !navigation.isBeingDismissed &&
                        navigation.transitionCoordinator == nil &&
                        navigation.topViewController.viewIfLoaded.window != nil;
                } attempt:0 completion:^(BOOL dismissSettled) {
                    [center postNotificationName:WXRepBallWorkbenchNotification object:nil];
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                        [self waitForNavigation:navigation ready:^BOOL{
                            return [navigation.topViewController isKindOfClass:WXMemberWorkbenchVC.class] &&
                                navigation.viewControllers.count == 1;
                        } attempt:0 completion:^(BOOL returned) {
                            [self check:[navigation.topViewController isKindOfClass:WXMemberWorkbenchVC.class]
                                message:@"The ball workspace action did not return to the member workbench"];
                            if (navigation.viewControllers.count > 1) {
                                [navigation popToRootViewControllerAnimated:NO];
                            }
                            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                                [self.window layoutIfNeeded];
                                [self verifyR1AndR2Regressions:navigation];
                            });
                        }];
                    });
                }];
            };
            if (settings) {
                [settings dismissViewControllerAnimated:NO completion:afterDismiss];
            } else {
                afterDismiss();
            }
        }];
    });
}

- (void)verifyRoleEditor:(UINavigationController *)navigation {
    UIViewController *webAI = [NSClassFromString(@"WXRepWebAIVC") new];
    UIViewController *personas = [NSClassFromString(@"WXRepPersonaListVC") new];
    [self check:webAI != nil && personas != nil message:@"WXRepWebAIVC or WXRepPersonaListVC class missing"];
    if (!personas) return;
    [navigation pushViewController:personas animated:NO];
    [personas.view layoutIfNeeded];
    UITableView *tbl = (UITableView *)FirstViewOfClass(personas.view, UITableView.class);
    [self check:tbl && tbl.numberOfSections >= 1 message:@"Persona list did not render sections"];
    [self savePreview:@"07-role-editor"];
    [navigation popViewControllerAnimated:NO];
}
- (void)auditCustomerOrdersRouteFor:(NSString *)customer row:(NSIndexPath *)path {
    // Use a separate stack so the history push cannot compete with the earlier customer preview transition.
    WXMemberCustomerVC *profile = [[WXMemberCustomerVC alloc] initWithWxid:customer];
    UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:profile];
    [profile loadViewIfNeeded];
    UITableView *profileTable = profile.tableView;
    if (path.section >= profileTable.numberOfSections || path.row >= [profileTable numberOfRowsInSection:path.section]) {
        [self check:NO message:@"Customer history row was missing from the isolated navigation stack"];
        return;
    }
    [profile tableView:profileTable didSelectRowAtIndexPath:path];
    UIViewController *destination = navigation.viewControllers.lastObject;
    [destination loadViewIfNeeded];
    UITableView *orders = [destination isKindOfClass:UITableViewController.class] ?
        ((UITableViewController *)destination).tableView : nil;
    [orders reloadData];
    NSIndexPath *first = [NSIndexPath indexPathForRow:0 inSection:0];
    UITableViewCell *empty = orders.numberOfSections > 0 && [orders numberOfRowsInSection:0] > 0 ?
        [orders.dataSource tableView:orders cellForRowAtIndexPath:first] : nil;
    BOOL opened = destination != profile && [destination.title isEqualToString:@"历史订单"] &&
        [empty.textLabel.text isEqualToString:@"暂无符合条件的订单"];
    [self check:opened message:[NSString stringWithFormat:@"Customer orders route: screen=%@ title=%@ first row=%@",
        NSStringFromClass(destination.class), destination.title, empty.textLabel.text]];
}

- (void)auditSettingsRoutes:(NSMutableString *)audit {
    NSArray<UITableViewController *> *hubs = @[
        (UITableViewController *)[WXSettingsVC managementPageForCustomers:NO],
        (UITableViewController *)[WXRepurchaseSettingsVC settingsHome]
    ];
    for (UITableViewController *hub in hubs) {
        UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:hub];
        [hub loadViewIfNeeded];
        UITableView *table = hub.tableView;
        for (NSInteger section = 0; section < table.numberOfSections; section++) {
            for (NSInteger row = 0; row < [table numberOfRowsInSection:section]; row++) {
                NSIndexPath *index = [NSIndexPath indexPathForRow:row inSection:section];
                [table.delegate tableView:table didSelectRowAtIndexPath:index];
                UIViewController *destination = navigation.topViewController;
                [destination loadViewIfNeeded];
                UITableView *childTable = (UITableView *)FirstViewOfClass(destination.view, UITableView.class);
                BOOL opened = destination != hub && destination.title.length && childTable.numberOfSections > 0;
                if ([destination.title isEqualToString:@"订单参数设置"] && destination != hub) {
                    UIScrollView *protectedForm = (UIScrollView *)ViewWithIdentifier(destination.view, @"sales-order-locked-settings");
                    opened = [protectedForm isKindOfClass:UIScrollView.class] && protectedForm.hidden &&
                        [destination.navigationItem.rightBarButtonItem.title isEqualToString:@"验证"];
                }
                [self check:opened message:[NSString stringWithFormat:@"Settings route unavailable: %@ %ld/%ld",
                    hub.title, (long)section, (long)row]];
                [audit appendFormat:@"Settings route %@ / %@: %@\n", hub.title,
                    destination.title ?: @"missing", opened ? @"opened" : @"failed"];
                if ([destination.title isEqualToString:@"客户通知"]) {
                    [UIView performWithoutAnimation:^{
                        [self check:SmokeRowWithTitle(childTable, @"预览通知效果") != nil &&
                            SmokeRowWithTitle(childTable, @"新版采购通知") == nil message:@"Duplicate notice preview rows"];
                        NSIndexPath *queryIndex = SmokeRowWithTitle(childTable, @"客户查询回复");
                        UITableViewCell *queryCell = queryIndex
                            ? [childTable.dataSource tableView:childTable cellForRowAtIndexPath:queryIndex] : nil;
                        [self check:[queryCell.textLabel.text isEqualToString:@"客户查询回复"] &&
                            [queryCell.detailTextLabel.text containsString:@"自动发送已暂停"] &&
                            !queryCell.accessoryView
                            message:@"Customer notifications still exposed the paused automatic sending"];
                        NSIndexPath *salutationIndex = SmokeRowWithTitle(childTable, @"客户称呼方式");
                        [self check:salutationIndex != nil message:@"The salutation settings entry was missing"];
                        if (!salutationIndex) return;
                        [childTable.delegate tableView:childTable didSelectRowAtIndexPath:salutationIndex];
                        UITableViewController *salutation = (UITableViewController *)navigation.topViewController;
                        [salutation loadViewIfNeeded];
                        WXSettings *settings = [WXSettings shared];
                        NSUInteger previousOptions = settings.salutationOptions;
                        settings.salutationOptions = WXNoticeSalutationGender;
                        NSIndexPath *nickname = [NSIndexPath indexPathForRow:0 inSection:0];
                        [salutation.tableView.delegate tableView:salutation.tableView didSelectRowAtIndexPath:nickname];
                        [self check:[salutation.title isEqualToString:@"客户称呼方式"] &&
                            settings.salutationOptions == (WXNoticeSalutationGender | WXNoticeSalutationNickname)
                            message:@"WeChat name and gender settings were not independently selectable"];
                        settings.salutationOptions = previousOptions;
                        [settings save];
                        [navigation popViewControllerAnimated:NO];

                        NSIndexPath *copyIndex = SmokeRowWithTitle(childTable, @"占位符文案");
                        [self check:copyIndex != nil message:@"The placeholder editor entry was missing"];
                        if (!copyIndex) return;
                        [childTable.delegate tableView:childTable didSelectRowAtIndexPath:copyIndex];
                        UITableViewController *copySettings = (UITableViewController *)navigation.topViewController;
                        [copySettings loadViewIfNeeded];
                        [self check:[copySettings.title isEqualToString:@"占位符文案"] &&
                            copySettings.tableView.numberOfSections == 4
                            message:@"Customer notice placeholder copy settings did not open"];
                        NSMutableArray *copyRows = [@[@"积分排名标题", @"升级提醒文案", @"升级福利文案", @"自定义展示内容"] mutableCopy];
                        for (NSString *token in [WXSettings noticeFieldTitleTokens])
                            [copyRows addObject:[NSString stringWithFormat:@"%@ 标题", token]];
                        UITableView *copyTable = copySettings.tableView;
                        NSMutableSet *actualRows = [NSMutableSet set];
                        for (NSInteger section = 0; section < copyTable.numberOfSections; section++) {
                            for (NSInteger index = 0; index < [copyTable numberOfRowsInSection:section]; index++) {
                                NSIndexPath *path = [NSIndexPath indexPathForRow:index inSection:section];
                                UITableViewCell *cell = [copyTable.dataSource tableView:copyTable cellForRowAtIndexPath:path];
                                if (cell.textLabel.text) [actualRows addObject:cell.textLabel.text];
                            }
                        }
                        [self check:[[NSSet setWithArray:copyRows] isSubsetOfSet:actualRows]
                            message:@"The grouped placeholder settings omitted a field"];
                        UIViewController *root = self.window.rootViewController;
                        self.window.rootViewController = navigation;
                        [self.window layoutIfNeeded];
                        [navigation.view layoutIfNeeded];
                        [self savePreview:@"13-notice-placeholder-copy"];
                        self.window.rootViewController = root;
                        [navigation popViewControllerAnimated:NO];
                        [destination performSelector:@selector(editPurchaseNoticeInNavigation:) withObject:navigation];
                        UIViewController *editor = navigation.topViewController;
                        [editor loadViewIfNeeded];
                        NSArray<UIBarButtonItem *> *buttons = editor.navigationItem.rightBarButtonItems;
                        [self check:[editor.title isEqualToString:@"拿货通知"] &&
                            [buttons.firstObject.title isEqualToString:@"保存"] &&
                            [buttons.lastObject.accessibilityLabel isEqualToString:@"文案操作"] &&
                            [buttons.lastObject.menu.children.firstObject.title isEqualToString:@"预览通知"] &&
                            [buttons.lastObject.menu.children.lastObject.title isEqualToString:@"调整显示顺序"]
                            message:@"Purchase notice actions did not return to the top-right menu"];
                    }];
                }
                if ([destination.title isEqualToString:@"运行诊断"]) {
                    [self check:[childTable numberOfRowsInSection:0] == 2 && [childTable numberOfRowsInSection:1] <= 4
                        message:@"Diagnostics did not keep the preview compact"];
                    NSUInteger last = [childTable numberOfRowsInSection:1] - 1;
                    [childTable.delegate tableView:childTable didSelectRowAtIndexPath:[NSIndexPath indexPathForRow:last inSection:1]];
                    UITableViewController *logs = (UITableViewController *)navigation.topViewController;
                    [logs loadViewIfNeeded];
                    [self check:[logs.title isEqualToString:@"操作日志"] && [logs.tableView numberOfRowsInSection:0] == 31
                        message:@"Full log screen did not paginate retained entries"];
                    [logs.tableView.delegate tableView:logs.tableView didSelectRowAtIndexPath:[NSIndexPath indexPathForRow:30 inSection:0]];
                    [self check:[logs.tableView numberOfRowsInSection:0] == 61 message:@"Load more did not show the next batch of logs"];
                }
                [navigation popToRootViewControllerAnimated:NO];
            }
        }
    }
}

- (void)auditLocalPersistence:(NSMutableString *)audit {
    WXPointsStore *store = [WXPointsStore sharedStore];
    for (NSUInteger n = 0; n < 205; n++) [store appendOpLog:@"模拟诊断" detail:@"fixture"];
    NSUInteger count = [store operationLogs].count;
    [audit appendFormat:@"Operation log count after adding 205 entries: %lu\n", (unsigned long)count];
    [self check:count == 200 message:@"Diagnostic log expected a 200-record cap"];

    NSFileManager *files = [NSFileManager defaultManager];
    NSString *db = [[store dataDirectory] stringByAppendingPathComponent:@"wxpoints_data.plist"];
    NSString *temporary = [db stringByAppendingString:@".audit"];
    NSString *name = [store backupFiles].firstObject;
    BOOL moved = name.length && [files moveItemAtPath:db toPath:temporary error:NULL];
    BOOL blocked = moved && [files createDirectoryAtPath:db withIntermediateDirectories:NO attributes:nil error:NULL];
    if (blocked) {
        BOOL reportedSuccess = [store restoreFromBackup:name];
        BOOL cleared = [store clearAllData];
        BOOL deleted = [store deleteWxid:@"fixture-member-merged"];
        [audit appendFormat:@"Restore with blocked database write returned success: %@\n", reportedSuccess ? @"YES" : @"NO"];
        [self check:!reportedSuccess && !cleared && !deleted && [store pointsForWxid:@"fixture-member-merged"] == 165
            message:@"Failed destructive operation changed the current ledger or reported success"];
        [files removeItemAtPath:db error:NULL];
    }
    if (moved) [files moveItemAtPath:temporary toPath:db error:NULL];
    [self check:blocked message:@"Could not prepare the isolated restore-failure probe"];
    NSString *legacy = @"fixture-legacy-backup.plist";
    NSString *file = [[store backupDirectory] stringByAppendingPathComponent:legacy];
    BOOL wrote = [files copyItemAtPath:db toPath:file error:NULL];
    [self check:wrote && [store restoreFromBackup:legacy] && [store pointsForWxid:@"fixture-member-merged"] == 165
        message:@"An older ledger-only backup could not be restored"];

    WXSettings *settings = [WXSettings shared];
    settings.showUpgradeReminder = YES;
    settings.showRankInNotice = YES;
    settings.upgradeBenefitTemplate = @"可享权益｜{下一等级} {下一等级福利}";
    settings.memberNoticeTemplates = @{WXMemberPurchaseKind:@"本次登记成功\n{升级福利}"};
    NSString *notice = [settings memberNoticeForKind:WXMemberPurchaseKind customer:@"fixture-member-merged"
        delta:10 meters:10 preview:YES];
    [self check:[notice containsString:@"可享权益｜银牌会员"] && ![notice containsString:@"{升级福利}"]
        message:@"Custom purchase template lost the configured upgrade benefit"];
    NSString *ordered = @"本次登记 {本次米数}\n会员福利 {等级福利}\n{排名行}\n推荐伙伴：{累计推荐人数} 人 🤝\n当前积分 {当前积分}";
    [self check:[settings savePurchaseNoticeTemplate:ordered] && [[settings purchaseNoticeTemplate] isEqual:ordered]
        message:@"Purchase template or manually arranged order did not persist"];
    NSString *preview = [settings previewNoticeText];
    [self check:![preview containsString:@"当前积分排名"] &&
        [preview rangeOfString:@"会员福利"].location < [preview rangeOfString:@"目前排名"].location &&
        [preview rangeOfString:@"目前排名"].location < [preview rangeOfString:@"当前积分 2400"].location
        message:@"Rank did not follow the chosen notification order"];

    NSString *activePreset = settings.activeTemplateName;
    NSMutableArray *presets = [settings.noticeTemplates mutableCopy];
    [presets addObject:@{@"name":@"测试未启用预设", @"addText":@"旧预设"}];
    settings.noticeTemplates = presets;
    [self check:[settings updatePurchasePresetNamed:@"测试未启用预设" text:@"只编辑未启用预设"] &&
        [[settings purchaseNoticeTemplate] isEqualToString:ordered] &&
        ![settings updatePurchasePresetNamed:activePreset text:@" \n "]
        message:@"Editing an inactive or empty preset changed the active message"];
    NSString *editedPreset = @"本次  {本次米数} 米\n\n{排名行}\n伙伴推荐：{累计推荐人数} 人 [握手]\n{自定义内容}\n会员福利：{等级福利}";
    [self check:[settings updatePurchasePresetNamed:activePreset text:editedPreset] &&
        [[settings purchaseNoticeTemplate] isEqualToString:editedPreset]
        message:@"The saved active preset and purchase editor did not synchronize"];
    settings.blockSpacing = NO;
    settings.customBlocks = @[];
    settings.showRankInNotice = YES;
    settings.showReferralCountInNotice = YES;
    [self check:[[settings previewNoticeText] containsString:@"目前排名：第 8 名[强]\n伙伴推荐：3 人 [握手]"]
        message:@"Referral and ranking rows did not render in the purchase notice"];
    settings.showReferralCountInNotice = NO;
    [self check:[[settings previewNoticeText] containsString:@"本次  2000 米\n\n目前排名：第 8 名[强]\n会员福利"]
        message:@"Rank label, manual spaces, or the blank line were lost in preview"];
    settings.noticeRankTitle = @"会员积分榜";
    NSString *rankedLive = [settings memberNoticeForKind:WXMemberPurchaseKind customer:@"fixture-member-merged"
        delta:10 meters:10 preview:NO];
    [self check:[[settings previewNoticeText] containsString:@"会员积分榜：第 8 名[强]"] &&
        [rankedLive containsString:@"会员积分榜：第 "] && ![rankedLive containsString:@"目前排名"]
        message:@"Custom rank title was not shared by preview and live notices"];
    settings.showRankInNotice = NO;
    NSString *live = [settings memberNoticeForKind:WXMemberPurchaseKind customer:@"fixture-member-merged"
        delta:10 meters:10 preview:NO];
    [self check:[live containsString:@"本次  10 米\n\n会员福利"] && ![live containsString:@"会员积分榜"]
        message:@"The live purchase message did not preserve the edited preset format"];
    settings.noticeFieldTitles = @{@"{本次米数}":@"本次采购量", @"{等级福利}":@"专属礼遇", @"{备注}":@"下单说明"};
    NSString *customTitles = [settings previewPurchaseNoticeTemplate:@"  采购米数：  {本次米数} 米\n会员福利：{等级福利}\n{备注}"];
    [self check:[customTitles containsString:@"  本次采购量：  2000 米\n专属礼遇："] &&
        [customTitles containsString:@"下单说明：预览备注"] && ![customTitles containsString:@"采购米数："]
        message:@"Per-field titles did not preserve configured whitespace and dynamic values"];
}

- (BOOL)backdateRecordsForWxid:(NSString *)wxid datesByRaw:(NSDictionary<NSString *, NSDate *> *)dates store:(WXPointsStore *)store {
    if (!wxid.length || !dates.count) return NO;
    [store flush];
    NSString *plistPath = [[store dataDirectory] stringByAppendingPathComponent:@"wxpoints_data.plist"];
    NSData *data = [NSData dataWithContentsOfFile:plistPath];
    if (!data) return NO;
    NSMutableDictionary *db = [NSPropertyListSerialization propertyListWithData:data
        options:NSPropertyListMutableContainers format:NULL error:NULL];
    if (![db isKindOfClass:[NSMutableDictionary class]]) return NO;
    NSString *resolved = [store resolvedWxidForWxid:wxid] ?: wxid;
    NSMutableDictionary *bucket = db[resolved];
    NSArray *records = [bucket isKindOfClass:[NSDictionary class]] ? bucket[@"records"] : nil;
    if (![records isKindOfClass:[NSArray class]]) return NO;

    NSDateFormatter *fmt = [NSDateFormatter new];
    fmt.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    fmt.calendar = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
    fmt.timeZone = [NSTimeZone timeZoneWithName:@"Asia/Shanghai"];
    fmt.dateFormat = @"yyyy-MM-dd HH:mm:ss";

    NSMutableArray *updated = [NSMutableArray arrayWithCapacity:records.count];
    NSUInteger changed = 0;
    for (id entry in records) {
        if (![entry isKindOfClass:[NSDictionary class]]) continue;
        NSMutableDictionary *m = [entry mutableCopy];
        NSDate *target = dates[m[@"raw"] ?: @""];
        if (target) {
            m[@"date"] = [fmt stringFromDate:target];
            m[@"stamp"] = @([target timeIntervalSince1970]);
            changed++;
        }
        [updated addObject:m];
    }
    if (!changed) return NO;
    bucket[@"records"] = updated;
    NSString *tmpBackup = @"fixture-r1-backdate.plist";
    NSString *backupPath = [[store backupDirectory] stringByAppendingPathComponent:tmpBackup];
    if (![db writeToFile:backupPath atomically:YES]) return NO;
    BOOL restored = [store restoreFromBackup:tmpBackup];
    [store deleteBackupFile:tmpBackup];
    [WXRepCommon invalidateCaches];
    [WXRepurchaseEngine invalidate];
    return restored;
}

- (void)verifyTimezoneConsistency {
    NSTimeZone *savedTZ = [NSTimeZone defaultTimeZone];
    NSString *tzCustomer = @"fixture-r1-timezone";
    @try {
        [NSTimeZone setDefaultTimeZone:[NSTimeZone timeZoneWithName:@"UTC"]];
        NSDateFormatter *shFmt = [NSDateFormatter new];
        shFmt.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        shFmt.calendar = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
        shFmt.timeZone = [NSTimeZone timeZoneWithName:@"Asia/Shanghai"];
        shFmt.dateFormat = @"yyyy-MM-dd";

        // 2030-06-15 00:00 +0800 is 2030-06-14 16:00 UTC -> catches UTC shift
        NSDate *fixedDate = [shFmt dateFromString:@"2030-06-15"];
        [self check:[[WXRepCommon dayKey:fixedDate] isEqualToString:@"20300615"]
            message:@"R1-3: WXRepCommon dayKey: shifted under UTC defaultTimeZone"];

        NSDate *roundTrip = [WXRepCommon dateFromDayKey:@"20300615"];
        [self check:roundTrip && [[shFmt stringFromDate:roundTrip] isEqualToString:@"2030-06-15"]
            message:@"R1-3: dateFromDayKey: shifted under UTC defaultTimeZone"];

        NSDate *todaySh = [shFmt dateFromString:[shFmt stringFromDate:[NSDate date]]];
        [self check:[[WXRepCommon dayKey:todaySh] isEqualToString:[WXRepCommon todayKey]] &&
            [WXRepCommon saveFollowUpForWxid:tzCustomer name:@"时区测试" result:@"跟进测试" note:@"" nextDate:todaySh] &&
            [[WXRepCommon scheduledFollowUpDayForWxid:tzCustomer] isEqualToString:[WXRepCommon todayKey]]
            message:@"R1-3: onFollow-equivalent Asia/Shanghai scheduling shifted under UTC"];
    } @finally {
        [NSTimeZone setDefaultTimeZone:savedTZ];
        NSMutableDictionary *own = [WXRepCommon readOwnStore];
        NSMutableDictionary *nextMap = [own[@"nextFollowUp"] isKindOfClass:[NSDictionary class]]
            ? [own[@"nextFollowUp"] mutableCopy] : [NSMutableDictionary dictionary];
        [nextMap removeObjectForKey:tzCustomer];
        own[@"nextFollowUp"] = nextMap;
        NSMutableDictionary *followedMap = [own[@"followed"] isKindOfClass:[NSDictionary class]]
            ? [own[@"followed"] mutableCopy] : [NSMutableDictionary dictionary];
        [followedMap removeObjectForKey:tzCustomer];
        own[@"followed"] = followedMap;
        NSArray *history = [own[@"history"] isKindOfClass:[NSArray class]] ? own[@"history"] : @[];
        NSMutableArray *cleanHistory = [NSMutableArray array];
        for (id item in history) {
            if ([item isKindOfClass:[NSDictionary class]] && [item[@"wxid"] isEqualToString:tzCustomer]) continue;
            [cleanHistory addObject:item];
        }
        own[@"history"] = cleanHistory;
        [WXRepCommon writeOwnStore:own];
        [WXRepurchaseEngine invalidate];
    }
}

- (void)verifyR1TodayEmptyAndExposure:(UINavigationController *)navigation {
    [WXRepurchaseEngine invalidate];
    [self check:[WXRepurchaseEngine todayList].count == 0
        message:@"R1-1: Precondition failed — expected empty todayList before adding 2-order fixture"];

    if (navigation.viewControllers.count > 1) {
        [navigation popToRootViewControllerAnimated:NO];
    }
    WXRepurchaseMainVC *mainVC = [WXRepurchaseMainVC new];
    [navigation pushViewController:mainVC animated:NO];
    [navigation.view setNeedsLayout];
    [navigation.view layoutIfNeeded];
    [mainVC.view setNeedsLayout];
    [mainVC.view layoutIfNeeded];

    UITableView *table = (UITableView *)FirstViewOfClass(mainVC.view, UITableView.class);
    [table reloadData];
    [table layoutIfNeeded];

    NSMutableArray<UILabel *> *labels = [NSMutableArray array];
    CollectLabelsInView(mainVC.view, labels);
    NSMutableString *allText = [NSMutableString string];
    for (UILabel *l in labels) {
        if (l.text.length) [allText appendFormat:@"%@\n", l.text];
    }
    NSIndexPath *emptyPath = [NSIndexPath indexPathForRow:0 inSection:0];
    UITableViewCell *emptyCell = [table cellForRowAtIndexPath:emptyPath]
        ?: [table.dataSource tableView:table cellForRowAtIndexPath:emptyPath];
    NSMutableArray<UILabel *> *emptyLabels = [NSMutableArray array];
    CollectLabelsInView(emptyCell.contentView, emptyLabels);
    NSMutableString *emptyText = [NSMutableString string];
    for (UILabel *l in emptyLabels) {
        if (l.text.length) [emptyText appendFormat:@"%@\n", l.text];
    }
    BOOL hasReasonCounts = ([emptyText containsString:@"免打扰"] || [emptyText containsString:@"观察"] ||
        [emptyText containsString:@"已跟进"]) &&
        [emptyText rangeOfString:@"[0-9]+" options:NSRegularExpressionSearch].location != NSNotFound;
    [self check:[emptyText containsString:@"今天没有待跟进客户"] &&
        hasReasonCounts && ![emptyText containsString:@"暂时无法读取客户数据"] &&
        ![allText containsString:@"暂时无法读取客户数据"]
        message:@"R1-1: WXRepurchaseMainVC empty state did not surface WXRepTodayEmptyReason counts"];

    UIButton *jumpBtn = FindButtonContaining(mainVC.view, @"全部") ?: FindButtonContaining(mainVC.view, @"查看");
    BOOL exposesOrderedRows = (table.numberOfSections > 1) || ([table numberOfRowsInSection:0] > 1) ||
        [allText containsString:@"秦"] || [allText containsString:@"陈测试"];
    [self check:(jumpBtn != nil || exposesOrderedRows)
        message:@"R1-1: WXRepurchaseMainVC neither exposed ordered/grace customers nor offered a quick jump"];

    if (jumpBtn) {
        [jumpBtn sendActionsForControlEvents:UIControlEventTouchUpInside];
        [mainVC.view layoutIfNeeded];
        UISegmentedControl *tabs = (UISegmentedControl *)FirstViewOfClass(mainVC.view, UISegmentedControl.class);
        [self check:tabs.selectedSegmentIndex == 3 &&
            CountIdentifier(mainVC.view, @"repurchase-customer-status") >= 1
            message:@"R1-1: Quick jump from empty Today page did not open All ordered customers"];
    }
    [navigation popToRootViewControllerAnimated:NO];
}

- (void)verifyR1TwoOrderCustomer:(WXPointsStore *)store {
    NSString *wxid = @"fixture-r1-two-order";
    [store setAlias:@"二单测试客户" forWxid:wxid];
    NSCalendar *cal = [WXRepCommon businessCalendar];
    NSDate *d25 = [cal dateByAddingUnit:NSCalendarUnitDay value:-25 toDate:[NSDate date] options:0];
    NSDate *d15 = [cal dateByAddingUnit:NSCalendarUnitDay value:-15 toDate:[NSDate date] options:0];
    BOOL ok1 = [store addDelta:60 meters:60 forWxid:wxid note:@"第1次下单" raw:@"r1-2-a"];
    BOOL ok2 = [store addDelta:60 meters:60 forWxid:wxid note:@"第2次下单" raw:@"r1-2-b"];
    BOOL backdated = ok1 && ok2 && [self backdateRecordsForWxid:wxid datesByRaw:@{@"r1-2-a": d25, @"r1-2-b": d15} store:store];

    WXRepCustomer *c = [WXRepurchaseEngine customerForWxid:wxid];
    BOOL inToday = NO;
    for (WXRepCustomer *item in [WXRepurchaseEngine todayList]) {
        if ([item.wxid isEqualToString:wxid]) { inToday = YES; break; }
    }
    [self check:backdated && c && c.purchaseCount == 2 && c.daysSince >= 15 &&
        c.state != WXRepStateActive && inToday
        message:@"R1-2: 2-order customer got stuck in Active/un-reminded black hole"];
}

- (void)verifyR2DataAndCommandRegressions:(WXPointsStore *)store settings:(WXSettings *)settings {
    // M1: #退货20米 瑕疵, #兑换100 茶具, #推荐2 老李介绍, invalid #退货20米 2026-11-20abc
    NSDictionary *retNote = WXParseAccountingCommand(@"#退货20米 瑕疵", settings, NULL);
    NSDictionary *redeemNote = WXParseAccountingCommand(@"#兑换100 茶具", settings, NULL);
    NSDictionary *refNote = WXParseAccountingCommand(@"#推荐2 老李介绍", settings, NULL);
    [self check:retNote && [retNote[@"kind"] isEqualToString:WXMemberReturnKind] &&
        [retNote[@"meters"] integerValue] == -20 && [retNote[@"delta"] integerValue] == -20 &&
        [retNote[@"note"] isEqualToString:@"瑕疵"] && !retNote[@"effectiveDate"] &&
        redeemNote && [redeemNote[@"kind"] isEqualToString:WXMemberRedemptionKind] &&
        [redeemNote[@"delta"] integerValue] == -100 && [redeemNote[@"meters"] integerValue] == 0 &&
        [redeemNote[@"note"] isEqualToString:@"茶具"] &&
        refNote && [refNote[@"kind"] isEqualToString:WXMemberReferralKind] &&
        [refNote[@"referralCount"] integerValue] == 2 && [refNote[@"note"] isEqualToString:@"老李介绍"] &&
        !WXParseAccountingCommand(@"#退货20米 2026-11-20abc", settings, NULL)
        message:@"R2-M1: Command note parsing failed"];

    // H1: Backdated return with earlier stamp does not erase today's purchase day
    NSString *h1Wxid = @"fixture-r2-h1-return";
    [store setAlias:@"退货日期测试" forWxid:h1Wxid];
    NSCalendar *cal = [WXRepCommon businessCalendar];
    NSDate *tenDaysAgo = [cal dateByAddingUnit:NSCalendarUnitDay value:-10 toDate:[NSDate date] options:0];
    BOOL h1Buy = [store addDelta:20 meters:20 forWxid:h1Wxid note:@"今日采购" raw:@"#下单20米"];
    BOOL h1Ret = [store addDelta:-20 meters:-20 forWxid:h1Wxid note:@"十天前退货" raw:@"#退货20米"
        kind:WXMemberReturnKind effectiveDate:tenDaysAgo error:NULL];
    [store flush];
    [WXRepurchaseEngine invalidate];
    WXRepCustomer *h1Cust = [WXRepurchaseEngine customerForWxid:h1Wxid];
    [self check:h1Buy && h1Ret && h1Cust && h1Cust.purchaseCount == 1 && h1Cust.daysSince == 0 &&
        [[WXRepCommon dayKey:h1Cust.lastPurchase] isEqualToString:[WXRepCommon todayKey]]
        message:@"R2-H1: Backdated return erased today's purchase day"];

    // H2: exportCSVPath skips reversed records and uses stamp date for backdated returns
    NSString *h2Wxid = @"fixture-r2-h2-csv";
    [store setAlias:@"导出过滤测试" forWxid:h2Wxid];
    BOOL h2Buy = [store addDelta:30 meters:30 forWxid:h2Wxid note:@"保留有效单" raw:@"h2-keep"];
    BOOL h2Ret = [store addDelta:-10 meters:-10 forWxid:h2Wxid note:@"十天前实际退货" raw:@"h2-ret"
        kind:WXMemberReturnKind effectiveDate:tenDaysAgo error:NULL];
    BOOL h2RevAdd = [store addDelta:99 meters:99 forWxid:h2Wxid note:@"已撤销流水" raw:@"h2-rev"];
    WXPointsRecord *toReverse = [store recordsForWxid:h2Wxid limit:1].firstObject;
    BOOL reversed = h2Buy && h2Ret && h2RevAdd && toReverse && [store reverseRecord:toReverse.recordID forWxid:h2Wxid error:NULL];
    NSDateFormatter *shDay = [NSDateFormatter new];
    shDay.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    shDay.calendar = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
    shDay.timeZone = [NSTimeZone timeZoneWithName:@"Asia/Shanghai"];
    shDay.dateFormat = @"yyyy-MM-dd";
    NSString *tenDaysStr = [shDay stringFromDate:tenDaysAgo];
    NSString *csvPath = [store exportCSVPath];
    NSString *csv = csvPath ? [NSString stringWithContentsOfFile:csvPath encoding:NSUTF8StringEncoding error:NULL] : @"";
    [self check:reversed && [csv containsString:@"保留有效单"] && [csv containsString:@"十天前实际退货"] &&
        [csv containsString:tenDaysStr] && ![csv containsString:@"已撤销流水"]
        message:@"R2-H2: exportCSVPath included reversed record or ignored backdated stamp"];

    // H3: setAlias: / pointsForWxid: on merged old wxid routes to merged target without orphan bucket
    NSString *h3Old = @"fixture-r2-h3-old";
    NSString *h3New = @"fixture-r2-h3-new";
    [store addDelta:40 meters:40 forWxid:h3Old note:@"旧号" raw:@"h3-old"];
    [store addDelta:15 meters:15 forWxid:h3New note:@"新号" raw:@"h3-new"];
    BOOL merged = [store mergeWxid:h3Old intoWxid:h3New];
    NSUInteger countBefore = [store totalCount];
    [store setAlias:@"合并后别名" forWxid:h3Old];
    [self check:merged && [store totalCount] == countBefore && [store pointsForWxid:h3Old] == 55 &&
        [[store aliasForWxid:h3New] isEqualToString:@"合并后别名"]
        message:@"R2-H3: Post-merge setAlias:/pointsForWxid: created orphan bucket or failed to route"];

    // H7: WXRepFriendlySalutation via renderTemplate:@"{称呼}"
    WXRepCustomer *salCust = [WXRepCustomer new];
    salCust.name = @"杭州华泰纺织有限公司";
    NSString *sal1 = [WXRepCommon renderTemplate:@"{称呼}" forCustomer:salCust];
    salCust.name = @"盛泽纺织-面辅料行";
    NSString *sal2 = [WXRepCommon renderTemplate:@"{称呼}" forCustomer:salCust];
    salCust.name = @"杭州华泰纺织-张敏";
    NSString *sal3 = [WXRepCommon renderTemplate:@"{称呼}" forCustomer:salCust];
    [self check:[sal1 isEqualToString:@"老板"] && [sal2 isEqualToString:@"老板"] && [sal3 isEqualToString:@"张敏"]
        message:@"R2-H7: Company-only name leaked instead of falling back to 老板"];

    // M3: setMuteDays:7 -> muteDaysLeftForWxid: == 7
    NSString *m3Wxid = @"fixture-r2-m3-mute";
    [WXRepCommon setMuteDays:7 forWxid:m3Wxid];
    [self check:[WXRepCommon muteDaysLeftForWxid:m3Wxid] == 7 && [WXRepCommon isMutedForWxid:m3Wxid]
        message:@"R2-M3: setMuteDays:7 off-by-one"];
    [WXRepCommon setMuteDays:0 forWxid:m3Wxid];

    // M4: reconcileCustomerAliases: preserves custom names
    NSString *m4Old = @"fixture-r2-m4-old";
    NSString *m4New = @"fixture-r2-m4-new";
    [WXRepCommon setCustomName:@"定制称呼王总" forWxid:m4Old];
    [WXRepCommon reconcileCustomerAliases:@{m4Old: m4New}];
    [self check:[[WXRepCommon customNameForWxid:m4New] isEqualToString:@"定制称呼王总"] &&
        ![WXRepCommon customNameForWxid:m4Old].length
        message:@"R2-M4: reconcileCustomerAliases dropped custom names"];

    // R3: Bidirectional Cloud Pull (idempotent redeem/reward sync, orphan guard, non-reversible, excluded from push)
    NSString *cloudWxid = @"fixture-r3-cloud-sync";
    [store addDelta:100 meters:100 forWxid:cloudWxid note:@"云端测试初始化" raw:@"#下单100米"
               kind:WXMemberPurchaseKind error:NULL];
    NSUInteger redBefore = [store redemptionCountForWxid:cloudWxid];
    NSArray *cloudBatch = @[
        @{@"record_id": @"cloud-redeem-smoke-1", @"wxid": cloudWxid, @"delta": @(-25), @"meters": @0,
          @"kind": @"redeem", @"note": @"商城兑换礼品", @"rep": @"mall", @"created_at": @1765000000},
        @{@"record_id": @"cloud-orphan-neg-1", @"wxid": @"fixture-r3-nonexistent-orphan", @"delta": @(-15), @"meters": @0,
          @"kind": @"redeem", @"note": @"孤立负分", @"rep": @"mall", @"created_at": @1765000001}
    ];
    NSUInteger applied1 = [store applyCloudEvents:cloudBatch];
    NSUInteger applied2 = [store applyCloudEvents:cloudBatch];
    BOOL seen1 = [store hasSeenCloudRecordID:@"cloud-redeem-smoke-1"];
    BOOL orphanSkipped = [store recordsForWxid:@"fixture-r3-nonexistent-orphan" limit:5].count == 0 &&
        ![[store allWxidsSortedByPoints] containsObject:@"fixture-r3-nonexistent-orphan"] &&
        [store pointsForWxid:@"fixture-r3-nonexistent-orphan"] == 0;
    BOOL ptsUpdated = ([store pointsForWxid:cloudWxid] == 75) && ([store redemptionCountForWxid:cloudWxid] == redBefore + 1);
    NSError *revCloudErr = nil;
    BOOL revCloudRefused = ![store reverseRecord:@"cloud-redeem-smoke-1" forWxid:cloudWxid error:&revCloudErr];
    BOOL excludedFromPush = YES;
    for (NSDictionary *ev in [store allSyncEvents]) {
        if ([ev[@"record_id"] isEqualToString:@"cloud-redeem-smoke-1"]) { excludedFromPush = NO; break; }
    }
    [self check:applied1 == 1 && applied2 == 0 && seen1 && orphanSkipped && ptsUpdated && revCloudRefused && excludedFromPush
        message:@"R3: Bidirectional cloud event pull idempotency or safety guard failed"];
    [store deleteWxid:cloudWxid];

    // R3-AppLock: backup code verification tolerates hyphens and spaces
    WXAppLock *lock = [WXAppLock shared];
    [lock setPassword:@"2468" hint:@"test" securityQuestion:@"" securityAnswer:@"" backupCode:@"ABCD-EFGH-2345"];
    [self check:[lock verifyBackupCode:@"abcd efgh 2345"] && [lock verifyBackupCode:@"ABCDEFGH2345"]
        message:@"R3: WXAppLock backup code normalization failed"];
    [lock removePassword];

    // R4: Repurchase calibration (7-15d cycle, 3-stage new customer funnel, Gemini preset)
    BOOL geminiUpgraded = NO;
    for (NSDictionary *p in [WXRepAIService presetTemplates]) {
        if ([p[@"name"] containsString:@"Gemini"]) {
            geminiUpgraded = [p[@"model"] isEqualToString:@"gemini-3.5-flash-lite"];
            break;
        }
    }
    [self check:[WXRepCommon advanceDays] == 3 && geminiUpgraded
        message:@"R4: Default advanceDays or Gemini preset model was not updated"];

    NSString *new18Wxid = @"fixture-r4-new18";
    NSString *sampleBulkWxid = @"fixture-r4-sample-bulk";
    NSCalendar *r4Cal = [WXRepCommon businessCalendar];
    NSDate *d18 = [r4Cal dateByAddingUnit:NSCalendarUnitDay value:-18 toDate:[NSDate date] options:0];
    NSDate *d12 = [r4Cal dateByAddingUnit:NSCalendarUnitDay value:-12 toDate:[NSDate date] options:0];
    NSDate *d11 = [r4Cal dateByAddingUnit:NSCalendarUnitDay value:-11 toDate:[NSDate date] options:0];
    [store addDelta:50 meters:50 forWxid:new18Wxid note:@"首单" raw:@"r4-new18" kind:WXMemberPurchaseKind error:NULL];
    [self backdateRecordsForWxid:new18Wxid datesByRaw:@{@"r4-new18": d18} store:store];
    [store addDelta:5 meters:5 forWxid:sampleBulkWxid note:@"打样" raw:@"r4-sb-1" kind:WXMemberPurchaseKind error:NULL];
    [store addDelta:100 meters:100 forWxid:sampleBulkWxid note:@"大货" raw:@"r4-sb-2" kind:WXMemberPurchaseKind error:NULL];
    [self backdateRecordsForWxid:sampleBulkWxid datesByRaw:@{@"r4-sb-1": d12, @"r4-sb-2": d11} store:store];
    WXRepCustomer *cNew18 = [WXRepurchaseEngine customerForWxid:new18Wxid];
    WXRepCustomer *cSampleBulk = [WXRepurchaseEngine customerForWxid:sampleBulkWxid];
    [self check:cNew18 && cNew18.state == WXRepStateDue && cSampleBulk && cSampleBulk.state != WXRepStateSleeping
        message:@"R4: New customer 15d push or sample+bulk 15d fallback failed"];
    NSDictionary *beforeFollow = [WXRepCommon readOwnStore];
    BOOL followed = [WXRepCommon saveFollowUpForWxid:new18Wxid name:@"测试" result:@"已跟进"
        note:@"" nextDate:NSDate.date];
    [WXRepCommon invalidateCaches];
    [WXRepurchaseEngine invalidate];
    [self check:followed && [WXRepCommon isFollowedToday:new18Wxid] &&
        ![[[WXRepurchaseEngine todayList] valueForKey:@"wxid"] containsObject:new18Wxid]
        message:@"Same-day appointment put a handled customer back in today's queue"];
    [WXRepCommon writeOwnStore:beforeFollow];
    [store deleteWxid:new18Wxid];
    [store deleteWxid:sampleBulkWxid];
    [WXRepurchaseEngine invalidate];

    // v0.20.1: Follow-up edit/delete, monthly/yearly ranking, recovery stats
    NSString *histWxid = @"fixture-v0201-hist";
    [WXRepCommon saveFollowUpForWxid:histWxid name:@"测试编辑" result:@"已发微信" note:@"初版备注" nextDate:nil];
    NSDictionary *latestH = [WXRepCommon latestFollowUpForWxid:histWxid];
    NSString *hStamp = latestH[@"stamp"];
    BOOL updatedH = hStamp.length && [WXRepCommon updateFollowHistoryMatchingWxid:histWxid stamp:hStamp result:@"已约看样" note:@"修改后备注"];
    NSDictionary *afterEditH = [WXRepCommon latestFollowUpForWxid:histWxid];
    BOOL deletedH = hStamp.length && [WXRepCommon deleteFollowHistoryMatchingWxid:histWxid stamp:hStamp];
    NSDictionary *afterDelH = [WXRepCommon latestFollowUpForWxid:histWxid];
    [self check:updatedH && [afterEditH[@"result"] isEqualToString:@"已约看样"] && [afterEditH[@"note"] isEqualToString:@"修改后备注"] && deletedH && !afterDelH
        message:@"v0.20.1: Follow-up history edit or delete failed"];

    // 统一口径断言：本月净采购（采购 - 退货）> 0 才计为当月已开单；净采购 <= 0 计为当月未开单
    NSString *netZeroWxid = @"fixture-r2-net-zero-month";
    [store setAlias:@"全退测试" forWxid:netZeroWxid];
    NSUInteger activeBefore = [[store ledgerSummaryForMonth:[NSDate date]][@"monthlyActiveCustomers"] unsignedIntegerValue];
    [store addDelta:50 meters:50 forWxid:netZeroWxid note:@"当月采50" raw:@"net-buy"];
    NSUInteger activeAfterBuy = [[store ledgerSummaryForMonth:[NSDate date]][@"monthlyActiveCustomers"] unsignedIntegerValue];
    [store addDelta:-50 meters:-50 forWxid:netZeroWxid note:@"当月退50" raw:@"net-ret" kind:WXMemberReturnKind effectiveDate:nil error:NULL];
    NSUInteger activeAfterReturn = [[store ledgerSummaryForMonth:[NSDate date]][@"monthlyActiveCustomers"] unsignedIntegerValue];
    NSDictionary *mBreak = [store monthlyMeterBreakdownForDate:[NSDate date]][netZeroWxid];
    [self check:activeAfterBuy == activeBefore + 1 && activeAfterReturn == activeBefore &&
        [mBreak[@"purchase"] integerValue] == 50 && [mBreak[@"return"] integerValue] == 50 && [mBreak[@"net"] integerValue] == 0
        message:@"Monthly active customer rule must require net meters (purchase - return) > 0"];

    NSDictionary *monthRank = [store rankingForPeriod:@"month" date:[NSDate date] error:NULL];
    NSDictionary *yearRank = [store rankingForPeriod:@"year" date:[NSDate date] error:NULL];
    NSDictionary *recThis = [WXRepurchaseEngine recoveryStatsForScope:WXRepReviewScopeThisMonth];
    NSDictionary *recLast = [WXRepurchaseEngine recoveryStatsForScope:WXRepReviewScopeLastMonth];
    NSDictionary *recAll  = [WXRepurchaseEngine recoveryStatsForScope:WXRepReviewScopeAllTime];
    [self check:[monthRank[@"period"] isEqualToString:@"month"] && [yearRank[@"period"] isEqualToString:@"year"] &&
        recThis[@"followedCount"] != nil && recLast[@"followedCount"] != nil && recAll[@"followedCount"] != nil
        message:@"Monthly/yearly ranking or recoveryStatsForScope failed"];
    NSArray *touches = @[@{@"wxid":@"review", @"stamp":@"2026-02-01 12:00:00"},
                         @{@"wxid":@"review", @"stamp":@"2026-01-31 13:00:00"}];
    NSArray *rows = @[
        @{@"date":@"2026-01-31 12:00:00", @"meters":@50},
        @{@"date":@"2026-02-01 13:00:00", @"meters":@10},
        @{@"date":@"2026-02-01 13:00:00", @"meters":@10},
        @{@"date":@"2026-02-02 13:00:00", @"meters":@30, @"order_id":@"a"},
        @{@"date":@"2026-02-03 13:00:00", @"meters":@(-5), @"order_id":@"a"},
        @{@"date":@"2026-02-02 13:00:00", @"meters":@20, @"order_id":@"b"},
        @{@"date":@"2026-02-03 13:00:00", @"meters":@(-20), @"order_id":@"b"},
        @{@"date":@"2026-02-03 13:00:00", @"meters":@40, @"reversed":@YES},
        @{@"date":@"2026-02-09 13:00:00", @"meters":@40}];
    NSDictionary *reviewDB = @{@"review":@{@"records":rows}};
    NSDate *reviewNow = [WXRepCommon parseDate:@"2026-02-10 12:00:00"];
    NSDictionary *feb = [WXRepurchaseEngine recoveryStatsForScope:WXRepReviewScopeThisMonth
        history:touches database:reviewDB now:reviewNow];
    NSDictionary *jan = [WXRepurchaseEngine recoveryStatsForScope:WXRepReviewScopeLastMonth
        history:touches database:reviewDB now:reviewNow];
    [self check:[feb[@"convertedOrders"] integerValue] == 3 && [feb[@"convertedMeters"] integerValue] == 45 &&
        [jan[@"convertedOrders"] integerValue] == 0 message:@"Review time, duplicate, edit, refund or attribution mismatch"];
}

- (void)verifyR2SafeAreaHeaders:(UINavigationController *)navigation {
    for (NSDictionary *spec in @[
        @{@"cls":@"WXRepLibraryVC", @"needle":@"话术"}
    ]) {
        UIViewController *vc = [NSClassFromString(spec[@"cls"]) new];
        [self check:vc != nil message:[NSString stringWithFormat:@"R2-H4: %@ class missing", spec[@"cls"]]];
        if (!vc) continue;
        [navigation pushViewController:vc animated:NO];
        [navigation.view setNeedsLayout];
        [navigation.view layoutIfNeeded];
        [vc.view setNeedsLayout];
        [vc.view layoutIfNeeded];
        UITableView *table = (UITableView *)FirstViewOfClass(vc.view, UITableView.class);
        [table layoutIfNeeded];

        CGRect navBarRect = [navigation.navigationBar convertRect:navigation.navigationBar.bounds
                                                           toView:navigation.view];
        NSMutableArray<UILabel *> *labels = [NSMutableArray array];
        CollectLabelsInView(vc.view, labels);
        UILabel *banner = nil;
        for (UILabel *l in labels) {
            if ([l.text containsString:spec[@"needle"]]) { banner = l; break; }
        }
        [self check:banner != nil message:[NSString stringWithFormat:@"R2-H4: %@ banner missing", spec[@"cls"]]];
        if (banner) {
            CGRect bannerRect = [banner convertRect:banner.bounds toView:navigation.view];
            [self check:CGRectGetMinY(bannerRect) >= CGRectGetMaxY(navBarRect) - 0.5
                message:[NSString stringWithFormat:@"R2-H4: %@ banner overlapped navigationBar (minY=%.1f navMaxY=%.1f)",
                    spec[@"cls"], CGRectGetMinY(bannerRect), CGRectGetMaxY(navBarRect)]];
        }
        [navigation popViewControllerAnimated:NO];
        [navigation.view setNeedsLayout];
        [navigation.view layoutIfNeeded];
    }
}

- (void)verifyR2MainThreadNameHydrationWithStore:(WXPointsStore *)store completion:(dispatch_block_t)done {
    NSString *knownWxid = @"fixture-r2-h6-hydration";
    [store addDelta:10 meters:10 forWxid:knownWxid note:@"姓名水合测试" raw:@"r2-h6"];
    [store flush];
    [WXRepurchaseEngine invalidate];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        (void)[WXRepurchaseEngine allCustomers];
        dispatch_async(dispatch_get_main_queue(), ^{
            WXRepCustomer *c = [WXRepurchaseEngine customerForWxid:knownWxid];
            [self check:c && [c.name isEqualToString:@"水合备注张总"]
                message:@"R2-H6: Background snapshot baked fallback wxid suffix instead of contact name"];
            if (done) done();
        });
    });
}

- (void)verifyR2PassWindowFocusExclusion:(UINavigationController *)navigation completion:(dispatch_block_t)done {
    [WXRepurchaseBall start];
    UIWindow *passWin = nil;
    for (UIWindow *w in self.window.windowScene.windows) {
        if ([w isKindOfClass:NSClassFromString(@"WXRepPassWindow")]) { passWin = w; break; }
    }
    if (!passWin) {
        for (UIWindow *w in [UIApplication sharedApplication].windows) {
            if ([w isKindOfClass:NSClassFromString(@"WXRepPassWindow")]) { passWin = w; break; }
        }
    }
    [self check:passWin != nil message:@"R2-C3: WXRepPassWindow was not attached to windowScene"];
    if (!passWin) { if (done) done(); return; }

    [navigation.view setNeedsLayout];
    [navigation.view layoutIfNeeded];
    UITextView *mainInput = [[UITextView alloc] initWithFrame:CGRectMake(20, 120, 260, 44)];
    mainInput.text = @"main-chat-draft";
    [navigation.topViewController.view addSubview:mainInput];

    UITextView *decoyInput = [[UITextView alloc] initWithFrame:CGRectMake(10, 10, 200, 44)];
    decoyInput.text = @"pass-window-decoy";
    [passWin.rootViewController.view addSubview:decoyInput];

    [passWin makeKeyWindow];
    UIViewController *topVC = [WXUIHelper topViewController];
    NSString *inputText = [WXInputHelper currentInputText];
    [self check:!passWin.isKeyWindow && topVC != nil && topVC != passWin.rootViewController && ![topVC.view isDescendantOfView:passWin]
        message:@"R2-C3: WXRepPassWindow became keyWindow or WXUIHelper.topViewController returned WXRepPassWindow"];
    [self check:[inputText isEqualToString:@"main-chat-draft"] && ![inputText isEqualToString:@"pass-window-decoy"]
        message:[NSString stringWithFormat:@"R2-C3: WXInputHelper read from WXRepPassWindow instead of main window (got=%@ top=%@)",
            inputText ?: @"<nil>", NSStringFromClass([topVC class])]];

    [[NSNotificationCenter defaultCenter] postNotificationName:WXRepBallSettingsNotification object:nil];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIViewController *mainPresented = navigation.presentedViewController;
        UIViewController *passPresented = passWin.rootViewController.presentedViewController;
        [self check:mainPresented != nil && passPresented == nil
            message:@"R2-C3: WXRepForegroundWindow selected WXRepPassWindow"];
        void (^cleanup)(void) = ^{
            [decoyInput removeFromSuperview];
            [mainInput removeFromSuperview];
            [self.window makeKeyWindow];
            if (done) done();
        };
        if (mainPresented) [navigation dismissViewControllerAnimated:NO completion:cleanup];
        else if (passPresented) [passWin.rootViewController dismissViewControllerAnimated:NO completion:cleanup];
        else cleanup();
    });
}

- (void)verifyR2MessageHookGuardsWithStore:(WXPointsStore *)store
                                navigation:(UINavigationController *)navigation
                                completion:(dispatch_block_t)done {
    CMessageMgr *mgr = [CMessageMgr new];
    NSUInteger baseCount = [store totalCount];

    // Step 1 (R2-C1): nil-self check (before CAccountMgr / WXP_MyWxid exist)
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:@"WXP_MyWxid"];
    SmokeMessageWrap *nilSelfWrap = [SmokeMessageWrap new];
    nilSelfWrap.m_nsFromUsr = @"wxid_c1_cust_a";
    nilSelfWrap.m_nsToUsr = @"wxid_c1_nilself_target";
    nilSelfWrap.m_nsContent = @"#下单111米";
    nilSelfWrap.m_nsMsgLocalID = @"c1-nilself-1";
    [mgr AsyncOnAddMsg:nilSelfWrap.m_nsFromUsr MsgWrap:nilSelfWrap];

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self check:mgr.passthroughCount == 1 && [store totalCount] == baseCount &&
            [store pointsForWxid:@"wxid_c1_nilself_target"] == 0
            message:@"R2-C1: Incoming command mutated ledger when self wxid was nil"];

        // Step 2 (R2-C1): Register CAccountMgr dynamically + WXP_MyWxid == @"wxid_boss_self"
        if (!NSClassFromString(@"CAccountMgr")) {
            Class acctCls = objc_allocateClassPair([NSObject class], "CAccountMgr", 0);
            objc_property_attribute_t attrs[] = { {"T", "@\"NSString\""}, {"C", ""}, {"N", ""} };
            class_addProperty(acctCls, "m_nsUsrName", attrs, 3);
            IMP getInst = imp_implementationWithBlock(^id(id objSelf) {
                static id inst;
                if (!inst) inst = [objSelf new];
                return inst;
            });
            class_addMethod(object_getClass(acctCls), @selector(getInstance), getInst, "@@:");
            IMP getter = imp_implementationWithBlock(^id(id objSelf) { return @"wxid_boss_self"; });
            class_addMethod(acctCls, @selector(m_nsUsrName), getter, "@@:");
            IMP setter = imp_implementationWithBlock(^(id objSelf, id val) { });
            class_addMethod(acctCls, @selector(setM_nsUsrName:), setter, "v@:@");
            objc_registerClassPair(acctCls);
        }
        [[NSUserDefaults standardUserDefaults] setObject:@"wxid_boss_self" forKey:@"WXP_MyWxid"];

        SmokeMessageWrap *roomWrap = [SmokeMessageWrap new];
        roomWrap.m_nsFromUsr = @"wxid_c1_cust_b";
        roomWrap.m_nsToUsr = @"123456@chatroom";
        roomWrap.m_nsContent = @"#下单222米";
        roomWrap.m_nsMsgLocalID = @"c1-room-1";
        [mgr AsyncOnAddMsg:roomWrap.m_nsFromUsr MsgWrap:roomWrap];

        SmokeMessageWrap *bossRoomWrap = [SmokeMessageWrap new];
        bossRoomWrap.m_nsFromUsr = @"wxid_boss_self";
        bossRoomWrap.m_nsToUsr = @"123456@chatroom";
        bossRoomWrap.m_nsContent = @"#下单333米";
        bossRoomWrap.m_nsMsgLocalID = @"c1-room-2";
        [mgr AsyncOnAddMsg:bossRoomWrap.m_nsFromUsr MsgWrap:bossRoomWrap];

        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self check:mgr.passthroughCount == 3 && [store totalCount] == baseCount &&
                [store pointsForWxid:@"123456@chatroom"] == 0 &&
                [store pointsForWxid:@"wxid_c1_cust_b"] == 0
                message:@"R2-C1: @chatroom command mutated ledger"];

            // Step 3 (R2-C2): Background-queue #设置 dispatch via CMessageMgr
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                SmokeMessageWrap *settingsWrap = [SmokeMessageWrap new];
                settingsWrap.m_nsFromUsr = @"wxid_boss_self";
                settingsWrap.m_nsToUsr = @"wxid_c2_target";
                settingsWrap.m_nsContent = @"#设置";
                settingsWrap.m_nsMsgLocalID = @"c2-settings-1";
                [mgr AsyncOnAddMsg:settingsWrap.m_nsFromUsr MsgWrap:settingsWrap];
            });

            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.60 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [[NSUserDefaults standardUserDefaults] removeObjectForKey:@"WXP_MyWxid"];
                UIViewController *presented = navigation.presentedViewController;
                [self check:[presented isKindOfClass:[UINavigationController class]]
                    message:@"R2-C2: Background-queue #设置 did not present workbench on main thread"];
                if (presented) [navigation dismissViewControllerAnimated:NO completion:done];
                else if (done) done();
            });
        });
    });
}

- (void)verifyFreightChatCommand:(UINavigationController *)navigation completion:(dispatch_block_t)done {
    [self recordStage:@"Freight chat command routes"];
    NSString *target = @"fixture-freight-command";
    BaseMsgContentViewController *chat = [BaseMsgContentViewController new];
    chat.contact = [SmokeChatContact new];
    chat.contact.userName = target;
    UIViewController *root = navigation.viewControllers.firstObject;
    [navigation setViewControllers:@[root, chat] animated:NO];
    [navigation.view layoutIfNeeded];
    UITextView *input = [[UITextView alloc] initWithFrame:CGRectMake(16, 100, 260, 44)];
    [chat.view addSubview:input];
    [chat.view layoutIfNeeded];
    WXSettings *settings = WXSettings.shared;
    BOOL reactive = settings.inputReactive, preview = settings.testMode;
    settings.inputReactive = YES;
    settings.testMode = NO;
    input.text = @"#运费补贴50";
    [NSNotificationCenter.defaultCenter postNotificationName:UITextViewTextDidChangeNotification object:input];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIViewController *typed = chat.presentedViewController;
        [self check:typed == nil && [input.text isEqualToString:@"#运费补贴50"]
            message:@"Mid-typing freight input must not hijack focus or clear text before sending"];
        void (^exerciseFallback)(void) = ^{
            CMessageMgr *manager = [CMessageMgr new];
            SmokeMessageWrap *outgoing = [SmokeMessageWrap new];
            outgoing.m_nsFromUsr = @"wxid_boss_self";
            outgoing.m_nsToUsr = target;
            outgoing.m_nsContent = @"#运费补贴+50元";
            outgoing.m_nsMsgLocalID = @"freight-command-fallback";
            [manager AsyncOnAddMsg:target MsgWrap:outgoing];
            [manager AsyncOnAddMsg:target MsgWrap:outgoing];
            dispatch_async(dispatch_get_main_queue(), ^{
                [self check:manager.passthroughCount == 0 &&
                    [chat.presentedViewController.title isEqualToString:@"确认运费操作"] &&
                    [[WXFreightStore.shared summaryForCustomer:target at:NSDate.date][@"balance"] integerValue] == 0
                    message:@"Outgoing freight fallback leaked, failed to confirm, or wrote before confirmation"];
                void (^finish)(void) = ^{
                    settings.inputReactive = reactive;
                    settings.testMode = preview;
                    [navigation setViewControllers:@[root] animated:NO];
                    done();
                };
                if (chat.presentedViewController) [chat dismissViewControllerAnimated:NO completion:finish];
                else finish();
            });
        };
        if (typed) [chat dismissViewControllerAnimated:NO completion:exerciseFallback];
        else exerciseFallback();
    });
}

- (void)verifyR1AndR2Regressions:(UINavigationController *)navigation {
    [self recordStage:@"Ledger, command and layout regressions"];
    WXPointsStore *store = [WXPointsStore sharedStore];
    WXSettings *settings = [WXSettings shared];
    [self verifyTimezoneConsistency];
    [self verifyR1TodayEmptyAndExposure:navigation];
    [self verifyR1TwoOrderCustomer:store];
    [self verifyR2DataAndCommandRegressions:store settings:settings];
    [self verifyR2SafeAreaHeaders:navigation];
    [self verifyR2MainThreadNameHydrationWithStore:store completion:^{
        [self verifyR2PassWindowFocusExclusion:navigation completion:^{
            [self verifyR2MessageHookGuardsWithStore:store navigation:navigation completion:^{
                [self verifyFreightChatCommand:navigation completion:^{
                  [self verifyRepurchaseLedgerRoster:store navigation:navigation completion:^{
                    UITableViewController *freight = [(UITableViewController *)[NSClassFromString(@"WXFreightSettingsVC") alloc]
                        initWithStyle:UITableViewStyleInsetGrouped];
                    NSArray *pages = @[
                        [WXSettingsVC managementPageForCustomers:YES],
                        freight,
                        [WXSettingsVC editorForTitle:@"客户通知" sections:@[@"客户通知", @"自定义展示"]],
                        [WXSettingsVC editorForTitle:@"会员等级" sections:@[@"会员等级", @"数据概览"]]
                    ];
                    [self saveRedesignPreviews:pages index:0 navigation:navigation];
                  }];
                }];
            }];
        }];
    }];
}

- (void)saveRedesignPreviews:(NSArray<UIViewController *> *)pages index:(NSUInteger)index
                 navigation:(UINavigationController *)navigation {
    if (index == pages.count) { [self verifyRedesignedSubpages:navigation]; return; }
    NSArray *names = @[@"16-customer-list", @"17-freight-settings", @"18-notice-settings", @"19-member-levels"];
    [navigation setViewControllers:@[navigation.viewControllers.firstObject, pages[index]] animated:NO];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self.window layoutIfNeeded];
        [self savePreview:names[index]];
        [self saveRedesignPreviews:pages index:index + 1 navigation:navigation];
    });
}

- (void)verifyRedesignedSubpages:(UINavigationController *)navigation {
    [self recordStage:@"Customer, freight and notification subpages"];
    NSString *customer = [WXPointsStore.sharedStore resolvedWxidForWxid:@"fixture-member-center"];
    WXFreightStore *freight = WXFreightStore.shared;
    NSDate *now = NSDate.date;
    NSDate *expiry = [WXFreightStore expirationFromDate:now preset:@"nextMonth" customDay:nil];
    [freight apply:@"grant" cents:20000 customer:customer expiresAt:expiry source:@"test"
        note:@"本机模拟测试" operation:@"fixture-design-grant" batch:nil at:now];
    [freight apply:@"debit" cents:5000 customer:customer expiresAt:nil source:@"test"
        note:@"运费抵扣测试" operation:@"fixture-design-debit" batch:nil at:now];
    NSDictionary *overview = [freight overviewAt:now];
    [self check:[overview[@"balance"] integerValue] >= 15000 && [overview[@"granted"] integerValue] >= 20000 &&
        [overview[@"used"] integerValue] >= 5000 message:@"Freight overview omitted real balance or monthly adjustments"];
    BOOL testMode = WXSettings.shared.testMode;
    WXSettings.shared.testMode = NO;
    UIViewController *root = navigation.viewControllers.firstObject;
    WXMemberCustomerVC *detail = [[WXMemberCustomerVC alloc] initWithWxid:customer];
    UITableViewController *freightPage = (UITableViewController *)[WXSettingsVC freightManagementPage];
    WXSettingsVC *notice = (WXSettingsVC *)[WXSettingsVC customerNoticePage];
    __block WXSettingsVC *customers = nil;

    NSString *(^describeNav)(void) = ^NSString *{
        NSMutableArray *stack = [NSMutableArray array];
        for (UIViewController *vc in navigation.viewControllers) [stack addObject:NSStringFromClass(vc.class)];
        UIViewController *top = navigation.topViewController;
        return [NSString stringWithFormat:@"stack=[%@], top=%@('%@'), presented=%@('%@'), navTC=%d, topTC=%d, win=%d",
            [stack componentsJoinedByString:@"->"],
            NSStringFromClass(top.class), top.title ?: @"",
            top.presentedViewController ? NSStringFromClass(top.presentedViewController.class) : @"none",
            top.presentedViewController.title ?: @"",
            navigation.transitionCoordinator != nil,
            top.transitionCoordinator != nil,
            top.viewIfLoaded.window != nil];
    };
    BOOL (^isTopClass)(NSString *) = ^BOOL(NSString *className) {
        Class cls = NSClassFromString(className);
        return cls && [navigation.topViewController isKindOfClass:cls];
    };
    BOOL (^selectRow)(UITableViewController *, NSInteger, NSInteger, NSString *) = ^BOOL(UITableViewController *page, NSInteger section, NSInteger row, NSString *label) {
        BOOL navOK = (page.navigationController == navigation);
        BOOL topOK = (navigation.topViewController == page);
        BOOL delOK = (page.tableView.delegate != nil);
        BOOL idleOK = (navigation.transitionCoordinator == nil);
        if (!(navOK && topOK && delOK && idleOK)) {
            NSString *msg = [NSString stringWithFormat:@"Pre-tap guard failed for %@ (navOK=%d, topOK=%d, delOK=%d, idleOK=%d, %@)",
                label, navOK, topOK, delOK, idleOK, describeNav()];
            [self recordStage:msg];
            [self check:NO message:msg];
            return NO;
        }
        [page.tableView.delegate tableView:page.tableView didSelectRowAtIndexPath:
            [NSIndexPath indexPathForRow:row inSection:section]];
        return YES;
    };
    BOOL (^tapButton)(NSString *, NSString *) = ^BOOL(NSString *identifier, NSString *label) {
        UIButton *btn = (UIButton *)ViewWithIdentifier(navigation.topViewController.view, identifier);
        if (![btn isKindOfClass:UIButton.class]) {
            NSString *msg = [NSString stringWithFormat:@"Pre-tap button '%@' missing for %@ (%@)",
                identifier, label, describeNav()];
            [self recordStage:msg];
            [self check:NO message:msg];
            return NO;
        }
        [btn sendActionsForControlEvents:UIControlEventTouchUpInside];
        return YES;
    };
    void (^pop)(void) = ^{ [navigation popViewControllerAnimated:NO]; };

    __block BOOL freightOpened = NO;
    __block BOOL batchOpened = NO;
    NSArray<NSDictionary *> *steps = @[
        @{@"label":@"set-detail", @"action":^{ [navigation setViewControllers:@[root, detail] animated:NO]; },
          @"ready":^BOOL{ return navigation.topViewController == detail && detail.navigationController == navigation && detail.tableView.delegate != nil && detail.tableView.numberOfSections >= 4; }},
        @{@"label":@"20-purchase-history", @"preview":@"20-purchase-history",
          @"action":^{ selectRow(detail, 1, 2, @"20-purchase-history"); },
          @"ready":^BOOL{ return isTopClass(@"WXCustomerRecordsVC"); }},
        @{@"label":@"pop-after-20", @"action":pop,
          @"ready":^BOOL{ return navigation.topViewController == detail; }},
        @{@"label":@"21-points-account", @"preview":@"21-points-account",
          @"action":^{ selectRow(detail, 1, 3, @"21-points-account"); },
          @"ready":^BOOL{ return isTopClass(@"WXCustomerRecordsVC"); }},
        @{@"label":@"pop-after-21", @"action":pop,
          @"ready":^BOOL{ return navigation.topViewController == detail; }},
        @{@"label":@"22-customer-freight", @"preview":@"22-customer-freight",
          @"action":^{ selectRow(detail, 3, 1, @"22-customer-freight"); },
          @"ready":^BOOL{ return isTopClass(@"WXCustomerFreightVC") && ViewWithIdentifier(navigation.topViewController.view, @"freight-ledger-filter") != nil; },
          @"afterReady":^(BOOL ready){ freightOpened = ready; }},
        @{@"label":@"23-freight-ledger", @"preview":@"23-freight-ledger",
          @"action":^{
              if (!freightOpened) return;
              UISegmentedControl *filter = (UISegmentedControl *)ViewWithIdentifier(navigation.topViewController.view, @"freight-ledger-filter");
              [self check:filter.numberOfSegments == 4 message:@"Freight history filter did not open"];
              filter.selectedSegmentIndex = 2;
              [filter sendActionsForControlEvents:UIControlEventValueChanged];
              UITableViewController *account = (UITableViewController *)navigation.topViewController;
              UITableViewCell *entry = [account.tableView.dataSource tableView:account.tableView
                  cellForRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:0]];
              [self check:[entry.textLabel.text containsString:@"50.00"]
                  message:[NSString stringWithFormat:@"Freight usage filter did not show the actual debit: %@", entry.textLabel.text]];
              [account.tableView scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:0]
                  atScrollPosition:UITableViewScrollPositionBottom animated:NO];
          }},
        @{@"label":@"24-freight-grant", @"preview":@"24-freight-grant",
          @"action":^{ if (freightOpened) tapButton(@"freight-account-grant", @"24-freight-grant"); },
          @"ready":^BOOL{ return !freightOpened || (isTopClass(@"WXFreightFormVC") && ViewWithIdentifier(navigation.topViewController.view, @"freight-form-amount") != nil); }},
        @{@"label":@"pop-after-24", @"action":^{ if (freightOpened) pop(); },
          @"ready":^BOOL{ return !freightOpened || (isTopClass(@"WXCustomerFreightVC") && ViewWithIdentifier(navigation.topViewController.view, @"freight-account-debit") != nil); }},
        @{@"label":@"25-freight-debit", @"preview":@"25-freight-debit",
          @"action":^{ if (freightOpened) tapButton(@"freight-account-debit", @"25-freight-debit"); },
          @"ready":^BOOL{ return !freightOpened || (isTopClass(@"WXFreightFormVC") && ViewWithIdentifier(navigation.topViewController.view, @"freight-form-amount") != nil); }},
        @{@"label":@"pop-after-25", @"action":^{ if (freightOpened) pop(); },
          @"ready":^BOOL{ return !freightOpened || (isTopClass(@"WXCustomerFreightVC") && ViewWithIdentifier(navigation.topViewController.view, @"freight-account-restore") != nil); }},
        @{@"label":@"26-freight-restore", @"preview":@"26-freight-restore",
          @"action":^{ if (freightOpened) tapButton(@"freight-account-restore", @"26-freight-restore"); },
          @"ready":^BOOL{ return !freightOpened || (isTopClass(@"WXFreightFormVC") && ViewWithIdentifier(navigation.topViewController.view, @"freight-form-amount") != nil); }},
        @{@"label":@"set-freight-page", @"action":^{ [navigation setViewControllers:@[root, freightPage] animated:NO]; },
          @"ready":^BOOL{ return navigation.topViewController == freightPage && freightPage.navigationController == navigation && freightPage.tableView.delegate != nil && freightPage.tableView.numberOfSections >= 1 && [freightPage.tableView numberOfRowsInSection:0] >= 1; }},
        @{@"label":@"open-freight-batch",
          @"action":^{ selectRow(freightPage, 0, 0, @"open-freight-batch"); },
          @"ready":^BOOL{ return isTopClass(@"WXFreightBatchVC") && ViewWithIdentifier(navigation.topViewController.view, @"freight-form-amount") != nil && ViewWithIdentifier(navigation.topViewController.view, @"freight-batch-estimate") != nil; },
          @"afterReady":^(BOOL ready){ batchOpened = ready; }},
        @{@"label":@"27-freight-batch", @"preview":@"27-freight-batch",
          @"action":^{
              if (!batchOpened) return;
              UITextField *amount = (UITextField *)ViewWithIdentifier(navigation.topViewController.view, @"freight-form-amount");
              amount.text = @"50";
              [amount sendActionsForControlEvents:UIControlEventEditingChanged];
              UILabel *estimate = (UILabel *)ViewWithIdentifier(navigation.topViewController.view, @"freight-batch-estimate");
              [self check:[estimate.text containsString:@"预计发放"]
                  message:[NSString stringWithFormat:@"Batch amount did not update the preview: %@", navigation.topViewController.title]];
          }},
        @{@"label":@"28-freight-confirm", @"preview":@"28-freight-confirm",
          @"action":^{ if (batchOpened) tapButton(@"freight-form-submit", @"28-freight-confirm"); },
          @"ready":^BOOL{ return !batchOpened || (navigation.topViewController.presentedViewController != nil && navigation.topViewController.presentedViewController.transitionCoordinator == nil); }}
    ];
    [self runDesignPreviewSteps:steps index:0 navigation:navigation describeNav:describeNav completion:^{
        UIViewController *batch = navigation.topViewController;
        if (batchOpened) {
            [self check:[batch.presentedViewController.title isEqualToString:@"确认批量发放"]
                message:[NSString stringWithFormat:@"Batch did not require a second confirmation (%@)", describeNav()]];
        }
        dispatch_block_t runNoticePhase = ^{
            NSArray<NSDictionary *> *noticeSteps = @[
                @{@"label":@"set-notice", @"action":^{ [navigation setViewControllers:@[root, notice] animated:NO]; },
                  @"ready":^BOOL{ return navigation.topViewController == notice; }},
                @{@"label":@"29-notice-template-editor", @"preview":@"29-notice-template-editor",
                  @"action":^{ [notice editPurchaseNoticeInNavigation:navigation]; },
                  @"ready":^BOOL{ return isTopClass(@"WXTextEditorVC") && ViewWithIdentifier(navigation.topViewController.view, @"notice-preview-switch") != nil; }},
                @{@"label":@"30-notice-preview", @"preview":@"30-notice-preview",
                  @"action":^{
                      UISegmentedControl *segment = (UISegmentedControl *)ViewWithIdentifier(navigation.topViewController.view, @"notice-preview-switch");
                      [self check:segment.numberOfSegments == 2 message:@"The template editor lost its preview switch"];
                      segment.selectedSegmentIndex = 1;
                      [segment sendActionsForControlEvents:UIControlEventValueChanged];
                  }},
                @{@"label":@"set-freight-for-expiry", @"action":^{ [navigation setViewControllers:@[root, freightPage] animated:NO]; },
                  @"ready":^BOOL{ return navigation.topViewController == freightPage && freightPage.navigationController == navigation; }},
                @{@"label":@"31-freight-custom-expiry", @"preview":@"31-freight-custom-expiry",
                  @"action":^{ [freightPage editExpirationDay]; },
                  @"ready":^BOOL{ return isTopClass(@"WXFreightExpiryVC"); }},
                @{@"label":@"set-customers-page",
                  @"action":^{
                      customers = (WXSettingsVC *)[WXSettingsVC managementPageForCustomers:YES];
                      [navigation setViewControllers:@[root, customers] animated:NO];
                  },
                  @"ready":^BOOL{ return navigation.topViewController == customers && customers.navigationItem.rightBarButtonItem != nil; }},
                @{@"label":@"32-customer-level-groups", @"preview":@"32-customer-level-groups",
                  @"action":^{
                      UIBarButtonItem *groups = customers.navigationItem.rightBarButtonItem;
                      [UIApplication.sharedApplication sendAction:groups.action to:groups.target from:groups forEvent:nil];
                  },
                  @"ready":^BOOL{ return isTopClass(@"WXLevelCustomersVC"); }}
            ];
            [self runDesignPreviewSteps:noticeSteps index:0 navigation:navigation describeNav:describeNav completion:^{
                WXSettings.shared.testMode = testMode;
                [self writeReport];
            }];
        };
        if (batch.presentedViewController) {
            [batch dismissViewControllerAnimated:NO completion:runNoticePhase];
        } else {
            runNoticePhase();
        }
    }];
}

- (void)waitForNavigation:(UINavigationController *)navigation
                    ready:(BOOL (^)(void))ready
                  attempt:(NSUInteger)attempt
               completion:(void (^)(BOOL settled))completion {
    [self.window layoutIfNeeded];
    UIViewController *top = navigation.topViewController;
    BOOL transitionIdle = (navigation.transitionCoordinator == nil && top.transitionCoordinator == nil);
    BOOL windowAttached = (top.viewIfLoaded.window != nil);
    BOOL targetReady = (!ready || ready());
    if (transitionIdle && windowAttached && targetReady) {
        completion(YES);
        return;
    }
    if (attempt >= 30) {
        completion(NO);
        return;
    }
    id<UIViewControllerTransitionCoordinator> tc = navigation.transitionCoordinator ?: top.transitionCoordinator;
    if (tc && attempt == 0) {
        __block BOOL advanced = NO;
        dispatch_block_t advance = ^{
            if (advanced) return;
            advanced = YES;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.08 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [self waitForNavigation:navigation ready:ready attempt:attempt + 1 completion:completion];
            });
        };
        [tc animateAlongsideTransition:nil completion:^(id<UIViewControllerTransitionCoordinatorContext> ctx) { advance(); }];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), advance);
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.10 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self waitForNavigation:navigation ready:ready attempt:attempt + 1 completion:completion];
    });
}

- (void)runDesignPreviewSteps:(NSArray<NSDictionary *> *)steps
                        index:(NSUInteger)index
                   navigation:(UINavigationController *)navigation
                  describeNav:(NSString *(^)(void))describeNav
                   completion:(dispatch_block_t)done {
    if (index >= steps.count) { done(); return; }
    NSDictionary *step = steps[index];
    NSString *label = step[@"label"] ?: [NSString stringWithFormat:@"step-%lu", (unsigned long)index];
    NSString *preview = step[@"preview"];
    dispatch_block_t action = step[@"action"];
    BOOL (^ready)(void) = step[@"ready"];
    void (^afterReady)(BOOL) = step[@"afterReady"];
    if (action) [UIView performWithoutAnimation:action];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.18 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self waitForNavigation:navigation ready:ready attempt:0 completion:^(BOOL settled) {
            [self.window layoutIfNeeded];
            if (!settled) {
                NSString *diag = [NSString stringWithFormat:@"Design navigation step '%@' timed out (%@)",
                    label, describeNav ? describeNav() : @""];
                [self recordStage:diag];
                [self check:NO message:diag];
            }
            if (afterReady) afterReady(settled);
            if (preview.length) [self savePreview:preview];
            [self runDesignPreviewSteps:steps index:index + 1 navigation:navigation describeNav:describeNav completion:done];
        }];
    });
}
- (void)verifyRepurchaseLedgerRoster:(WXPointsStore *)store navigation:(UINavigationController *)navigation
                          completion:(void (^)(void))done {
    NSString *wxid = @"fixture-repurchase-ledger-roster";
    NSString *name = @"仅建档测试会员";
    NSDictionary *originalFollowups = [[WXRepCommon readOwnStore] copy];
    NSDate *tomorrow = [[WXRepCommon businessCalendar] dateByAddingUnit:NSCalendarUnitDay value:1
        toDate:NSDate.date options:0];
    [self check:[WXRepCommon saveFollowUpForWxid:wxid name:name result:@"下次再联系" note:@"原有跟进备注" nextDate:tomorrow]
        message:@"Could not prepare an existing repurchase appointment"];
    (void)[WXRepurchaseEngine snapshot];
    // setAlias creates the ledger profile in memory and schedules its disk write for later.
    [store setAlias:name forWxid:wxid];
    WXRepSnapshot *fresh = [WXRepurchaseEngine snapshot];
    WXRepCustomer *customer = [WXRepurchaseEngine customerForWxid:wxid];
    [self check:customer && [customer.name isEqual:name] && [fresh.all containsObject:customer] &&
        ![fresh.today containsObject:customer] && customer.purchaseCount == 0 && customer.meters == 0
        message:@"A newly created ledger profile did not immediately appear in All, or acquired a fictitious purchase or due task"];

    [WXRepurchaseRouter install];
    [UIView performWithoutAnimation:^{
        [NSNotificationCenter.defaultCenter postNotificationName:@"WXRepOpenMainNotification" object:nil];
    }];
    UINavigationController *modal = (UINavigationController *)navigation.presentedViewController;
    UIViewController *main = [modal isKindOfClass:UINavigationController.class] ? modal.topViewController : nil;
    UISegmentedControl *tabs = (UISegmentedControl *)FirstViewOfClass(main.view, UISegmentedControl.class);
    UITableView *table = (UITableView *)FirstViewOfClass(main.view, UITableView.class);
    BOOL renderedProfile = NO;
    for (NSInteger row = 0; row < [table numberOfRowsInSection:0]; row++) {
        UITableViewCell *cell = [table.dataSource tableView:table cellForRowAtIndexPath:[NSIndexPath indexPathForRow:row inSection:0]];
        NSMutableArray<UILabel *> *labels = [NSMutableArray array];
        CollectLabelsInView(cell.contentView, labels);
        for (UILabel *label in labels) if ([label.text isEqual:name]) renderedProfile = YES;
    }
    [self check:[main isKindOfClass:WXRepurchaseMainVC.class] && tabs.selectedSegmentIndex == 3 && renderedProfile
        message:@"The floating-ball repurchase manager did not open All with the ledger-only customer's row"];
    [store flush];
    [WXRepCommon invalidateCaches];
    [WXRepurchaseEngine invalidate];
    WXRepCustomer *reloaded = [WXRepurchaseEngine customerForWxid:wxid];
    [self check:[reloaded.name isEqual:name] && [[WXRepCommon latestFollowUpForWxid:wxid][@"note"] isEqual:@"原有跟进备注"] &&
        [[WXRepCommon scheduledFollowUpDayForWxid:wxid] isEqual:[WXRepCommon dayKey:tomorrow]]
        message:@"Reloading the ledger roster lost an existing note or appointment"];
    [WXRepCommon writeOwnStore:originalFollowups];
    [store deleteWxid:wxid];
    if (modal) [navigation dismissViewControllerAnimated:NO completion:done];
    else done();
}

- (void)savePreview:(NSString *)name {
    if (self.previewNames && ![self.previewNames containsObject:name]) return;
    [self recordStage:[@"Capture " stringByAppendingString:name]];
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithBounds:self.window.bounds];
    NSData *data = [renderer PNGDataWithActions:^(UIGraphicsImageRendererContext *context) {
        [self.window drawViewHierarchyInRect:self.window.bounds afterScreenUpdates:YES];
    }];
    NSString *file = [NSString stringWithFormat:@"Documents/%@.png", name];
    [data writeToFile:[NSHomeDirectory() stringByAppendingPathComponent:file] atomically:YES];
}

- (void)checkSalesOrder:(BOOL)ok code:(NSString *)code {
    [self recordStage:[NSString stringWithFormat:@"Sales orders %@ %@", code, ok ? @"PASS" : @"FAIL"]];
    [self check:ok message:code];
}

- (void)verifySalesOrders {
    WXSettings *settings = WXSettings.shared;
    BOOL testMode = settings.testMode;
    settings.testMode = NO;
    WXPointsStore *store = WXPointsStore.sharedStore;
    WXFreightStore *freight = WXFreightStore.shared;
    NSString *customer = @"smoke-sales-customer";
    NSString *sampleCustomer = @"smoke-sales-sample";
    NSString *editCustomer = @"smoke-sales-edit";
    NSString *failureCustomer = @"smoke-sales-failure";
    NSString *password = @"smoke-package-password";
    NSString *previousBackup = [store exportFullBackupPackageWithPassword:password error:nil];

    NSDictionary *(^line)(NSString *, NSString *) = ^NSDictionary *(NSString *meters, NSString *price) {
        return [WXOrderEngine buildLineItemWithProductID:nil productName:@"烟测面料" spec:@"白色"
            lengthsRaw:meters unit:@"米" unitPrice:price source:@"manual" error:nil];
    };
    NSDictionary *(^makePreview)(NSString *, NSString *, NSString *, NSNumber *) =
        ^NSDictionary *(NSString *wxid, NSString *meters, NSString *subsidy, NSNumber *points) {
            NSDictionary *item = line(meters,@"28");
            if (!item) return nil;
            return [WXOrderCoordinator createOrderForCustomer:wxid name:@"隔离订单测试客户" items:@[item]
                freight:subsidy points:points remark:@"" previewOnly:YES error:nil];
        };
    NSDictionary *(^confirm)(NSDictionary *) = ^NSDictionary *(NSDictionary *order) {
        return [WXOrderCoordinator submitConfirmedOrderFromPreview:order currentChat:order[@"wxid"] ?: @""
            requiresLockedChat:YES error:nil];
    };
    void (^grant)(NSString *, NSString *) = ^(NSString *wxid, NSString *operation) {
        [freight apply:@"grant" cents:2500 customer:wxid expiresAt:[NSDate.date dateByAddingTimeInterval:3600]
            source:@"smoke" note:@"" operation:operation batch:nil at:NSDate.date];
    };
    NSInteger (^freightBalance)(NSString *) = ^NSInteger (NSString *wxid) {
        return [[freight summaryForCustomer:wxid at:NSDate.date][@"balance"] integerValue];
    };

    WXOrderParsedYardage *parsed = [WXOrderEngine parseYardageInput:@"38+42.5，25"];
    WXOrderParsedYardage *fullwidthParsed = [WXOrderEngine parseYardageInput:@"38＋42.5 25+"];
    [self checkSalesOrder:parsed.pieceCount == 3 && [parsed.totalMeterage isEqual:@"105.50"] &&
        fullwidthParsed.pieceCount == 3 && [fullwidthParsed.totalMeterage isEqual:@"105.50"] &&
        [line(@"38+42.5+25",@"28")[@"subtotal"] isEqual:@"2954.00"] code:@"S01-decimal-yardage"];
    [self checkSalesOrder:[WXOrderEngine parseYardageInput:@"100000"] &&
        ![WXOrderEngine parseYardageInput:@"100000.01"] && ![WXOrderEngine parseYardageInput:@"20+-1"] &&
        [[WXOrderEngine sanitizedDecimalInput:@"28.5.9" maxFractionDigits:2] isEqual:@"28.59"] &&
        ![WXOrderEngine summarizeItems:@[line(@"60000",@"1"),line(@"40000.01",@"1")] shippingSubsidy:@"" error:nil]
        code:@"S02-yardage-limits"];
    [self checkSalesOrder:!line(@"1",@"1.005") && !line(@"1",@"garbage") &&
        [WXOrderEngine centsFromDouble:10.0] == 1000 &&
        ![WXOrderEngine summarizeItems:@[line(@"1",@"1")] shippingSubsidy:@"2" error:nil]
        code:@"S03-price-and-freight-validation"];
    [self checkSalesOrder:[[WXOrderEngine rmbUppercaseFromDecimalString:@"100000001.01"] isEqual:@"壹亿零壹元零壹分"] &&
        [[WXOrderEngine rmbUppercaseFromDecimalString:@"0.00"] isEqual:@"零元整"] code:@"S04-uppercase-rmb"];

    grant(customer,@"sales-smoke-grant");
    NSDictionary *order = makePreview(customer,@"38+42.5+25",@"20",nil);
    NSString *shortID = [WXOrderEngine displayOrderIDForOrder:order ?: @{}];
    BOOL shortIDValid = [shortID rangeOfString:@"^DD[0-9]{6}-[0-9]{4}-[A-Z0-9]{4}$" options:NSRegularExpressionSearch].location != NSNotFound;
    [self checkSalesOrder:[order[@"status"] isEqual:@"preview"] && shortIDValid && [store pointsForWxid:customer] == 0 &&
        freightBalance(customer) == 2500 && [WXOrderStore ordersForCustomer:customer status:nil].count == 0
        code:@"S05-pending-no-accounting"];
    NSDictionary *overFreightPreview = makePreview(customer,@"38+42.5+25",@"30",nil);
    [self checkSalesOrder:![WXOrderCoordinator submitConfirmedOrderFromPreview:order currentChat:@"smoke-wrong-chat" requiresLockedChat:YES error:nil] &&
        ![WXOrderCoordinator submitConfirmedOrderFromPreview:overFreightPreview currentChat:customer requiresLockedChat:YES error:nil] &&
        [store pointsForWxid:customer] == 0 && freightBalance(customer) == 2500
        code:@"S06-confirm-chat-and-acknowledgement"];

    NSDictionary *confirmed = confirm(order);
    NSArray *records = [store recordsForWxid:customer limit:5];
    WXPointsRecord *record = records.firstObject;
    NSDictionary *dupHit = confirmed ? [WXOrderCoordinator recentDuplicateOrderForCustomer:customer
        totalMeterage:confirmed[@"total_meterage"]
         payableCents:[WXOrderEngine centsFromDecimalString:confirmed[@"payable_amount"]]
               within:60.0] : nil;
    [self checkSalesOrder:[confirmed[@"status"] isEqual:@"confirmed"] && [record.kind isEqual:@"purchase"] &&
        [store pointsForWxid:customer] == 105 && [store metersForWxid:customer] == 105 &&
        freightBalance(customer) == 500 && ![record.recordID isEqual:confirmed[@"order_id"]] &&
        dupHit != nil && [dupHit[@"order_id"] isEqual:confirmed[@"order_id"]] &&
        [[store pendingTransactionSyncOperations][record.recordID][@"kind"] isEqual:@"purchase"]
        code:@"S07-purchase-event-and-freight"];
    dispatch_queue_t replayQueue = dispatch_queue_create("smoke.order-replay", DISPATCH_QUEUE_CONCURRENT);
    dispatch_group_t replay = dispatch_group_create();
    for (NSUInteger i = 0; i < 2; i++) dispatch_group_async(replay, replayQueue, ^{ (void)confirm(order); });
    BOOL replayFinished = !dispatch_group_wait(replay,dispatch_time(DISPATCH_TIME_NOW, 4 * NSEC_PER_SEC));
    NSString *exactTenCustomer = @"smoke-sales-exact-ten";
    [freight apply:@"grant" cents:1000 customer:exactTenCustomer expiresAt:[NSDate.date dateByAddingTimeInterval:3600]
        source:@"smoke" note:@"" operation:@"sales-smoke-exact10-grant" batch:nil at:NSDate.date];
    NSDictionary *exactTenPreview = makePreview(exactTenCustomer, @"10", @"10.00", nil);
    NSDictionary *exactTenConfirmed = confirm(exactTenPreview);
    BOOL exactTenOK = exactTenConfirmed && [exactTenConfirmed[@"status"] isEqual:@"confirmed"] &&
        freightBalance(exactTenCustomer) == 0 && [store pointsForWxid:exactTenCustomer] == 10;
    [self checkSalesOrder:replayFinished && exactTenOK && [store metersForWxid:customer] == 105 && freightBalance(customer) == 500 &&
        [store recordsForWxid:customer limit:10].count == 1 code:@"S08-concurrent-replay"];

    NSString *spendID = NSUUID.UUID.UUIDString;
    [store applyCloudEvents:@[@{@"record_id":spendID,@"wxid":customer,@"delta":@(-100),@"kind":@"redeem",@"created_at":@1700000000}]];
    NSDictionary *preview = confirmed ? [WXOrderCoordinator returnPreview:confirmed] : nil;
    BOOL returned = preview && [WXOrderCoordinator returnOrder:confirmed reason:@"仅本机内部原因" acceptedPreview:preview error:nil];
    WXPointsRecord *returnedRecord = [store recordsForWxid:customer limit:1].firstObject;
    [self checkSalesOrder:returned && [preview[@"balance"] integerValue] == 5 && [preview[@"deduct"] integerValue] == 105 &&
        [preview[@"after"] integerValue] == -100 && [preview[@"debt"] integerValue] == 100 &&
        [store pointsForWxid:customer] == -100 && [store metersForWxid:customer] == 0 &&
        [returnedRecord.kind isEqual:@"return"] && ![returnedRecord.note containsString:@"内部"] && freightBalance(customer) == 2500
        code:@"S09-signed-return-after-redemption"];
    grant(sampleCustomer,@"sales-smoke-sample-grant");
    NSDictionary *sample = confirm(makePreview(sampleCustomer,@"0.50",@"1",@100));
    [self checkSalesOrder:[sample[@"points_awarded"] isEqual:@0] && [sample[@"status"] isEqual:@"confirmed"] &&
        ![store recordsForWxid:sampleCustomer limit:2].count && freightBalance(sampleCustomer) == 2400
        code:@"S10-sub-meter-local-only"];

    grant(failureCustomer,@"sales-smoke-failure-grant");
    NSDictionary *failure = makePreview(failureCustomer,@"5",@"1",nil);
    BOOL rollbacks = failure != nil;
    NSDictionary *initialQueue = [store pendingTransactionSyncOperations];
    for (NSInteger step = 1; step <= 4; step++) {
        [WXPointsStore failOrderWriteAfterStepForSmoke:step];
        BOOL blocked = !confirm(failure);
        [WXPointsStore failOrderWriteAfterStepForSmoke:0];
        rollbacks &= blocked && [store pointsForWxid:failureCustomer] == 0 && freightBalance(failureCustomer) == 2500 &&
            [WXOrderStore ordersForCustomer:failureCustomer status:nil].count == 0 &&
            [initialQueue isEqual:[store pendingTransactionSyncOperations]];
    }
    [self checkSalesOrder:rollbacks && confirm(failure) != nil && [store pointsForWxid:failureCustomer] == 5
        code:@"S11-transaction-write-rollback"];

    BOOL showBalance = settings.showFreightBalanceInNotice;
    NSDictionary *beforeNotice = [store pendingTransactionSyncOperations];
    settings.showFreightBalanceInNotice = NO;
    NSString *withoutFreight = [settings purchaseNoticeForCustomer:failureCustomer orderID:nil];
    settings.showFreightBalanceInNotice = YES;
    NSString *withFreight = [settings purchaseNoticeForCustomer:failureCustomer orderID:failure[@"order_id"]];
    settings.showFreightBalanceInNotice = showBalance;
    [self check:withoutFreight.length && withFreight.length && ![withoutFreight isEqual:withFreight] &&
        ![settings purchaseNoticeForCustomer:customer orderID:confirmed[@"order_id"]] &&
        [store pointsForWxid:failureCustomer] == 5 && freightBalance(failureCustomer) == 2400 &&
        [store recordsForWxid:failureCustomer limit:10].count == 1 &&
        [beforeNotice isEqual:[store pendingTransactionSyncOperations]] message:@"Notice replay mutated ledger or ignored freight settings"];

    NSDictionary *editing = confirm(makePreview(editCustomer,@"100",@"",nil));
    [WXAppLock.shared setPassword:@"473628" hint:@""];
    __block NSDictionary *priceEdit = nil;
    [WXAppLock.shared verifyOrderActionForSmoke:@"473628" completion:^(BOOL allowed) {
        if (allowed && editing) priceEdit = [WXOrderCoordinator editOrder:editing items:@[line(@"100",@"29")]
            freight:@"" points:@100 reason:@"调单价" error:nil];
    }];
    [self checkSalesOrder:[priceEdit[@"goods_amount"] isEqual:@"2900.00"] &&
        [store recordsForWxid:editCustomer limit:10].count == 1 && [store pointsForWxid:editCustomer] == 100
        code:@"S12-price-only-edit"];
    [store addDelta:-80 meters:0 forWxid:editCustomer note:@"smoke" raw:@"" kind:@"debit" error:nil];
    __block NSDictionary *latest = nil;
    [WXAppLock.shared verifyOrderActionForSmoke:@"473628" completion:^(BOOL allowed) {
        if (allowed && priceEdit) latest = [WXOrderCoordinator editOrder:priceEdit items:@[line(@"60",@"29")]
            freight:@"" points:@60 reason:@"改单" error:nil];
    }];
    // 删除测试须在下面的锁屏和移除测试密码之前执行。
    NSDictionary *beforeDelete = [store orderSnapshot];
    NSDictionary *productToDelete = beforeDelete[@"catalog"][@"烟测面料"];
    [self check:productToDelete && ![WXOrderStore deleteProduct:productToDelete error:nil]
        message:@"Catalog fixture missing or deletion bypassed authorization"];
    __block BOOL deleted = NO;
    [WXAppLock.shared verifyOrderActionForSmoke:@"473628" completion:^(BOOL allowed) {
        if (!allowed || !productToDelete) return;
        NSMutableDictionary *stale = [productToDelete mutableCopy];
        stale[@"price"] = @"123.45";
        [self check:![WXOrderStore deleteProduct:stale error:nil] message:@"Stale catalog snapshot accepted"];
        deleted = [WXOrderStore deleteProduct:productToDelete error:nil];
    }];
    NSDictionary *afterDelete = [store orderSnapshot];
    [self check:deleted && !afterDelete[@"catalog"][@"烟测面料"] message:@"Authorized deletion failed"];
    [self check:[beforeDelete[@"orders"] isEqual:afterDelete[@"orders"]] message:@"Catalog deletion changed orders"];

    [NSNotificationCenter.defaultCenter postNotificationName:UIApplicationProtectedDataWillBecomeUnavailable object:nil];
    BOOL invalidatedAfterLock = !WXAppLock.shared.orderActionAuthorized &&
        [[WXAppLock.shared valueForKey:@"lastVerifiedAt"] doubleValue] == 0;
    [WXAppLock.shared removePassword];
    [store addDelta:5 meters:0 forWxid:editCustomer note:@"smoke" raw:@"" kind:@"credit" error:nil];
    NSDictionary *latestPreview = latest ? [WXOrderCoordinator returnPreview:latest] : nil;
    [self checkSalesOrder:invalidatedAfterLock && latestPreview && [WXOrderCoordinator returnOrder:latest reason:@"" acceptedPreview:latestPreview error:nil] &&
        [store pointsForWxid:editCustomer] == -75 && [store metersForWxid:editCustomer] == 0 code:@"S13-repeated-edit-then-return"];
    [self checkSalesOrder:record.recordID.length && ![store reverseRecord:record.recordID forWxid:customer error:nil] &&
        ![store addDelta:-1 meters:-1 forWxid:failureCustomer note:@"smoke legacy return" raw:@"" kind:@"return" error:nil]
        code:@"S14-order-ledger-reversal-guard"];

    NSDictionary *state = [store orderSnapshot];
    NSDictionary *badParams = @{@"stamp_color":@{@"bad":@1}};
    BOOL oldRejected = previousBackup.length && ![store importFullBackupPackageFromURL:[NSURL fileURLWithPath:previousBackup]
        password:password error:nil];
    [self checkSalesOrder:[WXOrderStore validateBackupState:state] && ![WXOrderStore validateBackupState:@{@"version":@1,@"orders":@[]}] &&
        ![WXOrderStore validParameters:badParams] && oldRejected && [state isEqual:[store orderSnapshot]]
        code:@"S15-backup-schema-and-old-restore"];
    NSString *into = @"smoke-sales-merge-target";
    [store setAlias:@"隔离合并目标" forWxid:into];
    BOOL merged = [store mergeWxid:failureCustomer intoWxid:into];
    BOOL migrated = merged && [store pointsForWxid:into] == 5 && freightBalance(into) == 2400 &&
        [[WXOrderStore ordersForCustomer:into status:@"confirmed"].firstObject[@"order_id"] isEqual:failure[@"order_id"]];
    BOOL rolledBack = [store rollbackOrderCustomerMergeFrom:failureCustomer to:into] &&
        [[store resolvedWxidForWxid:failureCustomer] isEqual:failureCustomer] &&
        [store pointsForWxid:failureCustomer] == 5 && freightBalance(failureCustomer) == 2400 &&
        [[WXOrderStore ordersForCustomer:failureCustomer status:@"confirmed"].firstObject[@"order_id"] isEqual:failure[@"order_id"]];
    BOOL mergedAgain = [store mergeWxid:failureCustomer intoWxid:into];
    [store addDelta:3 meters:0 forWxid:into note:@"smoke after merge" raw:@"" kind:@"credit" error:nil];
    BOOL protectedNewData = ![store rollbackOrderCustomerMergeFrom:failureCustomer to:into] &&
        [store pointsForWxid:into] == 8 && [WXOrderStore ordersForCustomer:into status:@"confirmed"].count == 1;
    [self checkSalesOrder:migrated && rolledBack && mergedAgain && protectedNewData code:@"S16-customer-merge"];

    NSMutableDictionary *params = [[WXOrderStore defaultParameters] mutableCopy];
    params[@"show_unit_price"] = @NO;
    params[@"stamp_color"] = @"wechat_green";
    WXSalesSlipRenderResult *image = [WXSalesSlipRenderer renderSyncForOrder:order ?: @{} customerName:@"隔离烟测"
        customerLevel:@"" params:params];
    NSString *text = [WXOrderEngine confirmationTextForOrder:order ?: @{} customerName:@"隔离烟测" params:params];
    params[@"show_unit_price"] = @YES;
    WXSalesSlipRenderResult *pricedImage = [WXSalesSlipRenderer renderSyncForOrder:order ?: @{} customerName:@"隔离烟测"
        customerLevel:@"" params:params];
    [self checkSalesOrder:image.pixelWidth == 1125 && !image.clipOverflowCount && [image.stampHex isEqual:@"#07C160"] &&
        ![image.drawnColumns containsObject:@"unit_price"] && ![text containsString:@"¥"] &&
        ![text containsString:@"待确认"] && [text containsString:shortID] &&
        pricedImage.pixelWidth == 1125 && !pricedImage.clipOverflowCount &&
        [pricedImage.drawnColumns containsObject:@"unit_price"] && [pricedImage.drawnColumns containsObject:@"subtotal"]
        code:@"S17-slip-width-and-price-privacy"];
    if (pricedImage.image) [UIImagePNGRepresentation(pricedImage.image) writeToFile:
        [NSHomeDirectory() stringByAppendingPathComponent:@"Documents/34-sales-order-slip.png"] atomically:YES];
    NSString *segments = [@"" stringByPaddingToLength:159 withString:@"1.11+" startingAtIndex:0];
    NSMutableArray *dense = [NSMutableArray array];
    for (NSUInteger index = 0; index < 20; index++) {
        NSDictionary *entry = line(segments,@"1");
        if (entry) [dense addObject:entry];
    }
    NSMutableDictionary *oversized = [order mutableCopy];
    oversized[@"items_json"] = dense;
    WXSalesSlipRenderResult *bounded = [WXSalesSlipRenderer renderSyncForOrder:oversized ?: @{} customerName:@"压力测试"
        customerLevel:@"" params:[WXOrderStore defaultParameters]];
    [self checkSalesOrder:dense.count == 20 && bounded.image && bounded.pixelHeight <= 7500 &&
        (bounded.pixelWidth == 750 || bounded.pixelWidth == 1125) code:@"S18-slip-resource-limit"];
    settings.testMode = testMode;
}

- (NSArray<NSDictionary *> *)stageAFabrics {
    return @[
        [WXOrderEngine buildFabricNamed:@"烟测提花面料" height:@"2.8" color:@"1#" lengths:@"6" price:@"28" error:nil],
        [WXOrderEngine buildFabricNamed:@"烟测提花面料" height:@"2.80米" color:@"4#" lengths:@"5" price:@"28" error:nil],
        [WXOrderEngine buildFabricNamed:@"烟测提花面料" height:@"2.8" color:@"9#" lengths:@"15" price:@"28" error:nil],
        [WXOrderEngine buildFabricNamed:@"烟测提花面料" height:@"3.2" color:@"5#" lengths:@"15" price:@"32" error:nil],
        [WXOrderEngine buildFabricNamed:@"烟测高密白纱" height:@"2.8" color:@"01#" lengths:@"20" price:@"18" error:nil]
    ];
}
- (void)verifyStageA {
    [self recordStage:@"Stage A draft, currency, templates and freight"];
    NSArray *lines = [self stageAFabrics];
    NSArray *groups = [WXSalesOrderDraft groupsForItems:lines];
    WXSalesOrderDraft *draft = [WXSalesOrderDraft new];
    draft.savedItems = [lines subarrayWithRange:NSMakeRange(0,4)];
    draft.fields = @{@"product":@"烟测高密白纱",@"height":@"2.8",@"color":@"01#",@"meters":@"20",@"price":@"18"};
    NSArray *effective = [draft effectiveDraftItems:nil];
    NSDictionary *summary = [WXOrderEngine summarizeItems:effective shippingSubsidy:@"20" error:nil];
    BOOL groupsOK = groups.count == 3 && effective.count == 5 && [groups[0][@"quantity"] isEqual:@"26.00"] &&
        [groups[0][@"details"] containsObject:@"9#(15米)"] && [summary[@"goods_amount"] isEqual:@"1568.00"] &&
        [summary[@"payable_amount"] isEqual:@"1548.00"] && [summary[@"default_points"] isEqual:@61];
    [self check:groupsOK message:@"Stage A draft failed to include live row or group equivalent heights"];
    NSDictionary *changed = [WXOrderEngine buildFabricNamed:@"烟测提花面料" height:@"2.8" color:@"9#" lengths:@"15+12" price:@"28" error:nil];
    if (changed && effective.count == 5) {
        NSMutableArray *edited = [effective mutableCopy]; edited[2] = changed;
        NSArray *editedGroups = [WXSalesOrderDraft groupsForItems:edited];
        [self check:editedGroups.count == 3 && [editedGroups[0][@"details"] containsObject:@"9#(15+12米)"] &&
            [editedGroups[0][@"quantity"] isEqual:@"38.00"] message:@"Stage A single-color edit totals were incorrect"];
    } else [self check:NO message:@"Stage A single-color edit fixture unavailable"];

    WXSettings *settings = WXSettings.shared;
    BOOL testMode = settings.testMode; settings.testMode = NO;
    NSString *customer = @"smoke-stagea-reissue";
    NSDictionary *preview = [WXOrderCoordinator createOrderForCustomer:customer name:@"阶段A烟测" items:effective
        freight:@"20" points:nil remark:@"初版" previewOnly:YES error:nil];
    BOOL before = ![WXOrderStore ordersForCustomer:customer status:nil].count;
    NSString *previewShortID = [WXOrderEngine displayOrderIDForOrder:preview ?: @{}];
    BOOL previewShortIDOK = [previewShortID rangeOfString:@"^DD[0-9]{6}-[0-9]{4}-[A-Z0-9]{4}$" options:NSRegularExpressionSearch].location != NSNotFound;
    NSString *previewPlainText = [WXOrderEngine confirmationTextForOrder:preview ?: @{} customerName:@"阶段A烟测" params:[WXOrderStore defaultParameters]];
    [self check:before && preview && previewShortIDOK && [previewPlainText containsString:previewShortID] &&
        ![previewPlainText containsString:@"待确认"] &&
        [WXPointsStore.sharedStore pointsForWxid:customer] == 0
        message:@"Stage A one-step preview wrote ledger/orders, missed short display ID, or leaked pending badge"];
    [self check:[WXOrderCoordinator customer:@"smoke-sales-failure" matchesLockedChat:@"smoke-sales-merge-target"] &&
        ![WXOrderCoordinator customer:customer matchesLockedChat:@"different-chat"] message:@"Stage A canonical chat comparison failed"];
    settings.testMode = testMode;

    for (NSString *identifier in @[@"en_US",@"zh_CN"]) {
        NSNumberFormatter *source = [NSNumberFormatter new];
        source.locale = [NSLocale localeWithLocaleIdentifier:identifier];
        source.numberStyle = NSNumberFormatterDecimalStyle;
        NSString *amount = [source stringFromNumber:@28.5];
        NSString *value = [WXOrderEngine yuan:amount];
        NSString *plain = [WXOrderEngine confirmationTextForOrder:preview customerName:@"阶段A烟测" params:[WXOrderStore defaultParameters]];
        [self check:[value isEqual:@"¥28.50"] && [plain containsString:@"¥"] && ![plain containsString:@"$"]
            message:[@"Stage A yuan formatting failed for " stringByAppendingString:identifier]];
    }

    NSDate *now = [NSDate dateWithTimeIntervalSince1970:1765000000];
    for (NSArray *expectation in @[@[@24,@0,@0],@[@25,@20,@5],@[@30,@20,@0],@[@55,@50,@5],
        @[@60,@50,@0],@[@85,@100,@5],@[@90,@100,@0]]) {
        NSDate *last = [now dateByAddingTimeInterval:-[expectation[0] integerValue]*86400];
        NSDictionary *warning = [WXSalesOrderDraft freightWarningForBalance:1234 lastPurchase:last lastGrant:nil now:now];
        [self check:[warning[@"rate"] integerValue] == [expectation[1] integerValue] &&
            [warning[@"remaining"] integerValue] == [expectation[2] integerValue] &&
            [warning[@"cents"] integerValue] == 1234*[expectation[1] integerValue]/100
            message:[NSString stringWithFormat:@"Stage A freight warning incorrect at %@ days",expectation[0]]];
    }
    NSString *inactive = @"smoke-stagea-freight";
    WXFreightStore *freight = WXFreightStore.shared;
    NSDate *granted = [NSDate.date dateByAddingTimeInterval:-25*86400];
    [freight apply:@"grant" cents:12000 customer:inactive expiresAt:nil source:@"smoke" note:@"" operation:NSUUID.UUID.UUIDString
        batch:nil at:granted];
    NSData *freightBefore = [NSData dataWithContentsOfFile:freight.storeFilePath];
    NSDictionary *readonly = [freight readOnlyOrderFreightForCustomer:inactive at:NSDate.date];
    [self check:[readonly[@"balance"] integerValue] == 12000 && [readonly[@"lastGrant"] isEqual:granted] &&
        [freightBefore isEqual:[NSData dataWithContentsOfFile:freight.storeFilePath]] message:@"Stage A freight warning must perform no writes"];

    NSDictionary *base = [WXOrderStore defaultParameters];
    NSDictionary *imported = [WXSalesSlipTemplates parseJSON:@"{\"id\":\"local-test\",\"name\":\"导入样式\",\"layoutStyle\":\"brand_card\",\"scale\":{\"font\":1.1}}" error:nil];
    NSMutableDictionary *library = [base mutableCopy];
    if (imported) library[@"custom_templates"] = @[[WXSalesSlipTemplates JSONForTemplate:imported]];
    library[@"default_template"] = @"local-test";
    NSDictionary *removed = [WXSalesSlipTemplates parametersByDeletingTemplateID:@"local-test" from:library];
    [self check:[WXOrderStore validParameters:library] && [removed[@"default_template"] isEqual:@"erp"] &&
        ![removed[@"custom_templates"] count] && [WXOrderStore validParameters:removed]
        message:@"Stage A template backup schema or fallback failed"];
    for (NSString *bad in @[@"{", @"[]", @"{\"id\":\"x\",\"name\":\"x\",\"layoutStyle\":\"erp_table\",\"colors\":{\"text\":\"#FF\"}}",
        @"{\"id\":\"x\",\"name\":\"x\",\"layoutStyle\":\"erp_table\",\"scale\":{\"font\":9}}"]) {
        NSError *error = nil;
        [self check:![WXSalesSlipTemplates parseJSON:bad error:&error] && error != nil message:@"Stage A malformed JSON accepted"];
    }
    NSArray *paths = @[@"34-sales-order-slip",@"35-sales-order-brand",@"36-sales-order-matrix"];
    [[WXSalesSlipTemplates builtIns] enumerateObjectsUsingBlock:^(NSDictionary *design, NSUInteger i, BOOL *stop) {
        NSDictionary *params = [WXSalesSlipTemplates renderParameters:base template:design hidePrices:NO];
        WXSalesSlipRenderResult *sample = [WXSalesSlipRenderer renderSyncForOrder:preview customerName:@"阶段A烟测" customerLevel:nil params:params];
        NSDictionary *hidden = [WXSalesSlipTemplates renderParameters:base template:design hidePrices:YES];
        WXSalesSlipRenderResult *secret = [WXSalesSlipRenderer renderSyncForOrder:preview customerName:@"阶段A烟测" customerLevel:nil params:hidden];
        NSString *plain = [WXOrderEngine confirmationTextForOrder:preview customerName:@"阶段A烟测" params:hidden];
        [self check:sample.pixelWidth == 1125 && sample.image && secret.image &&
            ![secret.drawnColumns containsObject:@"unit_price"] && ![plain containsString:@"¥"]
            message:[@"Stage A render or hidden pricing failed: " stringByAppendingString:design[@"name"]]];
        if (sample.image) {
            NSString *file = [NSString stringWithFormat:@"Documents/%@.png",paths[i]];
            [UIImagePNGRepresentation(sample.image) writeToFile:[NSHomeDirectory() stringByAppendingPathComponent:file] atomically:YES];
        }
    }];
    // Verify P1-04 unified evaluatedDraft vs strict effectiveDraftItems:&err semantics
    WXSalesOrderDraft *partialDraft = [WXSalesOrderDraft new];
    partialDraft.savedItems = [lines subarrayWithRange:NSMakeRange(0,4)];
    partialDraft.fields = @{@"product":@"半截录入品名"};
    partialDraft.freight = @"20.00";
    NSDictionary *partialEval = [partialDraft evaluatedDraft];
    NSError *strictErr = nil;
    NSArray *strictResult = [partialDraft effectiveDraftItems:&strictErr];
    [self check:[partialEval[@"hasActiveInput"] boolValue] && ![partialEval[@"activeValid"] boolValue] &&
        [partialEval[@"items"] count] == 4 && !strictResult && strictErr != nil
        message:@"Stage A evaluatedDraft and strict effectiveDraftItems semantics diverged"];

    // Verify P0-03 hidden freight line still preserves real payable_amount (¥1548.00, never ¥1568.00)
    NSMutableDictionary *noFreightParams = [[WXOrderStore defaultParameters] mutableCopy];
    noFreightParams[@"show_shipping_subsidy"] = @NO;
    NSString *noFreightText = [WXOrderEngine confirmationTextForOrder:preview customerName:@"阶段A烟测" params:noFreightParams];
    WXSalesSlipRenderResult *noFreightImg = [WXSalesSlipRenderer renderSyncForOrder:preview customerName:@"阶段A烟测" customerLevel:nil params:noFreightParams];
    [self check:[noFreightText containsString:@"实付：¥1548.00"] && ![noFreightText containsString:@"运费抵扣"] &&
        noFreightImg.image && !noFreightImg.clipOverflowCount
        message:@"Stage A hiding freight deduction altered real payable amount"];

    // Verify P1-07 MAX(lastPurchase, lastGrant) chooses the more recent active date
    NSDate *older = [now dateByAddingTimeInterval:-30 * 86400];
    NSDate *recent = [now dateByAddingTimeInterval:-10 * 86400];
    NSDictionary *recentPurchaseWarn = [WXSalesOrderDraft freightWarningForBalance:1234 lastPurchase:recent lastGrant:older now:now];
    NSDictionary *recentGrantWarn = [WXSalesOrderDraft freightWarningForBalance:1234 lastPurchase:older lastGrant:recent now:now];
    [self check:!recentPurchaseWarn && !recentGrantWarn message:@"Stage A freight warning did not take MAX(lastPurchase, lastGrant)"];

    // Verify P1-08 max-size valid 20-group long order auto-paginates safely within <= 7500px per page
    NSMutableArray *manyDistinct = [NSMutableArray array];
    NSString *longSegs = @"38.5+42.5+25.5+19.5+31.2+28.8+40+35.5+38.5+42.5+25.5+19.5+31.2+28.8+40+35.5+"
                         @"38.5+42.5+25.5+19.5+31.2+28.8+40+35.5+38.5+42.5+25.5+19.5+31.2+28.8+40+35.5";
    for (NSUInteger idx = 1; idx <= 20; idx++) {
        NSString *pName = [NSString stringWithFormat:@"超长多款分页测试高精密雪尼尔提花加厚遮光窗帘主布环保高温定型专供面料样本展示专款极长品名检验编号%02lu", (unsigned long)idx];
        NSString *pColor = [NSString stringWithFormat:@"%02lu#极地暖米白高克重加厚遮光定制专色批次甲级质检认证核对说明标注字段校验附加备注扩展超长展示色号%02lu", (unsigned long)idx, (unsigned long)idx];
        NSDictionary *item = [WXOrderEngine buildFabricNamed:pName height:@"2.8" color:pColor
            lengths:longSegs price:@"28.50" error:nil];
        if (item) [manyDistinct addObject:item];
    }
    NSDictionary *hugeOrder = [WXOrderCoordinator createOrderForCustomer:customer name:@"超长分页测试" items:manyDistinct
        freight:@"" points:nil remark:@"超长分页压测备注：本单包含二十款独立品名与三十二匹细码用于验证超长销货单自动安全分页机制，确认每页高度均严格控制在七千五百像素以内且无任何裁剪溢出或信息丢失，方便客户与仓库逐页核对签收无误后安排发货。"
        previewOnly:YES error:nil];
    WXSalesSlipRenderResult *pagedRes = hugeOrder ? [WXSalesSlipRenderer renderSyncForOrder:hugeOrder customerName:@"超长分页测试"
        customerLevel:nil params:[WXSalesSlipTemplates renderParameters:base template:[WXSalesSlipTemplates builtIns][2] hidePrices:NO]] : nil;
    BOOL pagesValid = hugeOrder && pagedRes.image && pagedRes.pages.count >= 2 && !pagedRes.clipOverflowCount;
    for (UIImage *pg in pagedRes.pages ?: @[]) {
        pagesValid &= CGImageGetHeight(pg.CGImage) <= 7500;
    }
    [self check:pagesValid message:@"Stage A 20-group super-long order failed safe pagination"];

    // Verify ERP table column width variants (large amounts, 1.15 font scale, no details, hidden prices, long order)
    NSDictionary *bigAmountItem = [WXOrderEngine buildFabricNamed:@"高精密大额检验面料" height:@"2.8" color:@"08#深咖"
        lengths:@"38.5+42.5+24" price:@"128.50" error:nil];
    NSDictionary *bigOrder = bigAmountItem ? [WXOrderCoordinator createOrderForCustomer:customer name:@"大额ERP测试"
        items:@[bigAmountItem] freight:@"" points:nil remark:@"" previewOnly:YES error:nil] : nil;
    NSDictionary *erpScaledTpl = [WXSalesSlipTemplates parseJSON:@"{\"id\":\"erp-scaled\",\"name\":\"缩放ERP\",\"layoutStyle\":\"erp_table\",\"visibleFields\":{\"color\":false,\"segments\":false},\"scale\":{\"font\":1.15,\"spacing\":1.1}}" error:nil];
    WXSalesSlipRenderResult *erpBigRes = bigOrder ? [WXSalesSlipRenderer renderSyncForOrder:bigOrder customerName:@"大额ERP测试"
        customerLevel:nil params:[WXSalesSlipTemplates renderParameters:base template:[WXSalesSlipTemplates builtIns][0] hidePrices:NO]] : nil;
    WXSalesSlipRenderResult *erpScaledRes = (bigOrder && erpScaledTpl) ? [WXSalesSlipRenderer renderSyncForOrder:bigOrder customerName:@"大额ERP测试"
        customerLevel:nil params:[WXSalesSlipTemplates renderParameters:base template:erpScaledTpl hidePrices:NO]] : nil;
    NSDictionary *erpHiddenParams = erpScaledTpl ? [WXSalesSlipTemplates renderParameters:base template:erpScaledTpl hidePrices:YES] : nil;
    WXSalesSlipRenderResult *erpHiddenRes = (bigOrder && erpHiddenParams) ? [WXSalesSlipRenderer renderSyncForOrder:bigOrder customerName:@"大额ERP测试"
        customerLevel:nil params:erpHiddenParams] : nil;
    NSString *erpHiddenText = (bigOrder && erpHiddenParams) ? [WXOrderEngine confirmationTextForOrder:bigOrder customerName:@"大额ERP测试" params:erpHiddenParams] : @"";
    WXSalesSlipRenderResult *erpLongRes = hugeOrder ? [WXSalesSlipRenderer renderSyncForOrder:hugeOrder customerName:@"超长分页测试"
        customerLevel:nil params:[WXSalesSlipTemplates renderParameters:base template:[WXSalesSlipTemplates builtIns][0] hidePrices:NO]] : nil;
    BOOL erpLongOK = erpLongRes.image && erpLongRes.pages.count >= 1 && !erpLongRes.clipOverflowCount;
    for (UIImage *pg in erpLongRes.pages ?: @[]) erpLongOK &= CGImageGetHeight(pg.CGImage) <= 7500;
    [self check:erpBigRes.pixelWidth == 1125 && erpBigRes.image && !erpBigRes.clipOverflowCount &&
        erpScaledRes.image && !erpScaledRes.clipOverflowCount &&
        erpHiddenRes.image && !erpHiddenRes.clipOverflowCount &&
        ![erpHiddenRes.drawnColumns containsObject:@"unit_price"] && ![erpHiddenText containsString:@"¥"] && erpLongOK
        message:@"Stage A ERP column width variants (large amount, font scale, no details, hidden price, long order) failed"];

    // Verify P1-09 product import preview stats (added/existing/conflict/overflow) and 40-height guard
    NSMutableArray *over40 = [NSMutableArray array];
    for (NSUInteger h = 1; h <= 41; h++) {
        [over40 addObject:@{@"product_name":@"超限门幅品", @"height":[NSString stringWithFormat:@"%lu.0", (unsigned long)h], @"unit_price":@"20.00"}];
    }
    NSDictionary *overPreview = [WXOrderStore previewProductImport:over40];
    [self check:[overPreview[@"added"] integerValue] == 40 && [overPreview[@"overflow"] integerValue] == 1
        message:@"Stage A product import preview failed to flag >40 height overflow"];

    [self check:[WXOrderStore parseProductImport:@"烟测  面料  2.8  28\n烟测白纱 3.6 32" error:nil].count == 2 &&
        ![WXOrderStore parseProductImport:@"坏品名 2.8 abc" error:nil] message:@"Stage A product paste validation failed"];
}

- (void)writeReport {
    [self verifyCloudAndFreightTransactions];
    [self verifySalesOrders];
    [self verifyStageA];
    [self captureSalesOrderDrawer];
}

static NSUInteger WXSmokeCountLabels(UIView *view) {
    NSUInteger count = [view isKindOfClass:UILabel.class] ? 1 : 0;
    for (UIView *sub in view.subviews) count += WXSmokeCountLabels(sub);
    return count;
}

- (void)verifyDualChannelAndBallKeyboardAvoidance:(dispatch_block_t)done {
    [self recordStage:@"Verify one-step dual-channel isolation, 390x844 single-screen drawer, and ball keyboard avoidance"];
    // 1. 390x844 标准屏单品零滚动 + 常用产品库按钮零重影验收
    NSString *cleanCustomer = @"smoke-stagea-single-screen";
    [WXSalesOrderDraft clearDraftForCustomer:cleanCustomer];
    UIView *host390 = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 390, 844)];
    host390.backgroundColor = UIColor.systemBackgroundColor;
    [self.window addSubview:host390];
    UIViewController *drawer390 = [NSClassFromString(@"WXChatQuickDrawerVC") new];
    [drawer390 setValue:cleanCustomer forKey:@"rawWxid"];
    [drawer390 setValue:cleanCustomer forKey:@"lockedChatWxid"];
    [drawer390 setValue:cleanCustomer forKey:@"resolvedWxid"];
    [drawer390 setValue:@"标准屏单品客户" forKey:@"customerName"];
    UIEdgeInsets winSafe = self.window.safeAreaInsets;
    drawer390.additionalSafeAreaInsets = UIEdgeInsetsMake(MAX(0, 47.0 - winSafe.top), 0, MAX(0, 34.0 - winSafe.bottom), 0);
    UIViewController *parentVC = self.window.rootViewController;
    [parentVC addChildViewController:drawer390];
    drawer390.view.frame = host390.bounds;
    [host390 addSubview:drawer390.view];
    [drawer390 didMoveToParentViewController:parentVC];
    UIView *sheet390 = [drawer390 valueForKey:@"glassSheet"];
    sheet390.transform = CGAffineTransformIdentity;
    [host390 setNeedsLayout];
    [host390 layoutIfNeeded];
    [drawer390.view setNeedsLayout];
    [drawer390.view layoutIfNeeded];

    UIScrollView *scroll390 = (UIScrollView *)ViewWithIdentifier(drawer390.view, @"sales-drawer-form-scroll");
    UIButton *catalog390 = (UIButton *)ViewWithIdentifier(drawer390.view, @"sales-order-catalog");
    UIView *product390 = ViewWithIdentifier(drawer390.view, @"sales-order-product");
    BOOL zeroScroll390 = scroll390 && scroll390.bounds.size.height > 100 &&
        scroll390.contentSize.height <= scroll390.bounds.size.height + 1.0;
    BOOL allControlsVisible390 = YES;
    for (NSString *ident in @[@"sales-order-product", @"sales-order-height", @"sales-order-spec",
                              @"sales-order-meters", @"sales-order-price", @"sales-order-add",
                              @"sales-order-remark", @"sales-order-submit", @"sales-order-catalog"]) {
        UIView *ctrl = ViewWithIdentifier(drawer390.view, ident);
        CGRect f = ctrl ? [ctrl convertRect:ctrl.bounds toView:drawer390.view] : CGRectZero;
        allControlsVisible390 &= (ctrl && !ctrl.hidden && f.size.width > 10 && f.size.height > 10 &&
            CGRectContainsRect(drawer390.view.bounds, f));
    }
    NSUInteger catalogLabels = catalog390 ? WXSmokeCountLabels(catalog390) : 99;
    BOOL catalogClean = catalog390 && catalogLabels <= 1 && product390 &&
        !CGRectIntersectsRect([product390 convertRect:product390.bounds toView:drawer390.view],
                              [catalog390 convertRect:catalog390.bounds toView:drawer390.view]);
    [self check:zeroScroll390 && allControlsVisible390
        message:[NSString stringWithFormat:@"Stage A 390x844 single-screen drawer failed zero-scroll or visibility (contentH=%.1f boundsH=%.1f visible=%d)",
            scroll390.contentSize.height, scroll390.bounds.size.height, allControlsVisible390]];
    [self check:catalogClean
        message:[NSString stringWithFormat:@"Stage A catalog button ghosting or overlap detected (labels=%lu)", (unsigned long)catalogLabels]];
    [drawer390 willMoveToParentViewController:nil];
    [drawer390.view removeFromSuperview];
    [drawer390 removeFromParentViewController];
    [host390 removeFromSuperview];

    // 2. 双通道物理隔离验收：原版纯文字短通知直填聊天输入框 + 剪贴板仅单据图（无文本覆盖冲突）
    WXSettings *settings = WXSettings.shared;
    BOOL savedTestMode = settings.testMode;
    BOOL savedAutoFill = settings.autoFillNotice;
    settings.testMode = NO;
    settings.autoFillNotice = YES;
    NSString *dualCustomer = @"smoke-dual-channel";
    [WXFreightStore.shared apply:@"grant" cents:1000 customer:dualCustomer
        expiresAt:[NSDate.date dateByAddingTimeInterval:3600] source:@"smoke" note:@""
        operation:@"smoke-dual-grant" batch:nil at:NSDate.date];
    NSDictionary *dualItem = [WXOrderEngine buildFabricNamed:@"双通道提花" height:@"2.8" color:@"01#米白"
        lengths:@"10" price:@"20" error:nil];
    NSDictionary *dualPreview = dualItem ? [WXOrderCoordinator createOrderForCustomer:dualCustomer name:@"双通道客户"
        items:@[dualItem] freight:@"10.00" points:nil remark:@"顺丰" previewOnly:YES error:nil] : nil;
    NSDictionary *dualConfirmed = dualPreview ? [WXOrderCoordinator submitConfirmedOrderFromPreview:dualPreview
        currentChat:dualCustomer requiresLockedChat:YES error:nil] : nil;
    WXSalesSlipRenderResult *dualSlip = dualConfirmed ? [WXSalesSlipRenderer renderSyncForOrder:dualConfirmed
        customerName:@"双通道客户" customerLevel:nil params:[WXOrderStore defaultParameters]] : nil;

    BaseMsgContentViewController *chat = [BaseMsgContentViewController new];
    chat.contact = [SmokeChatContact new];
    chat.contact.userName = dualCustomer;
    chat.view.backgroundColor = UIColor.systemBackgroundColor;
    UITextView *chatInput = [[UITextView alloc] initWithFrame:CGRectMake(12, 360, 320, 44)];
    chatInput.editable = YES;
    chatInput.text = @"";
    [chat.view addSubview:chatInput];
    UIViewController *previous = self.window.rootViewController;
    self.window.rootViewController = [[UINavigationController alloc] initWithRootViewController:chat];
    [self.window layoutIfNeeded];

    UIPasteboard.generalPasteboard.string = @"旧剪贴板文本-双通道前";
    Class drawerCls = NSClassFromString(@"WXChatQuickDrawerVC");
    NSData *dualPNG = dualSlip.pngData ?: (dualSlip.image ? UIImagePNGRepresentation(dualSlip.image) : nil);
    NSDictionary *delivery = (dualConfirmed && dualPNG && dualSlip.image)
        ? [drawerCls deliverOneStepOrderForSmoke:dualConfirmed lockedChat:dualCustomer resolvedCustomer:dualCustomer
                                        pagePNGs:@[dualPNG] pageImages:@[dualSlip.image] textFallbackOnly:NO]
        : nil;
    NSString *expectedShortNotice = [settings renderNoticeForWxid:dualCustomer delta:10 meters:10 note:@"顺丰" isAdd:YES];
    NSString *actualInputText = chatInput.text ?: @"";
    NSString *pbStringAfter = UIPasteboard.generalPasteboard.string;
    NSData *pbPNGAfter = [UIPasteboard.generalPasteboard dataForPasteboardType:@"public.png"];
    BOOL noAmountSummaryInNotice = ![actualInputText containsString:@"实付"] &&
        ![actualInputText containsString:@"货款"] && ![actualInputText containsString:@"¥"];
    BOOL dualChannelOK = [delivery[@"filled"] boolValue] && [delivery[@"copiedImage"] boolValue] &&
        [actualInputText isEqualToString:expectedShortNotice] && noAmountSummaryInNotice &&
        pbStringAfter.length == 0 && pbPNGAfter.length > 0 && [pbPNGAfter isEqualToData:dualPNG] &&
        [WXPointsStore.sharedStore pointsForWxid:dualCustomer] == 10 &&
        [[WXFreightStore.shared summaryForCustomer:dualCustomer at:NSDate.date][@"balance"] integerValue] == 0;
    [self check:dualChannelOK
        message:[NSString stringWithFormat:@"Stage A dual-channel isolation failed (filled=%@ copied=%@ pbText=%@ pngLen=%lu input=%@)",
            delivery[@"filled"], delivery[@"copiedImage"], pbStringAfter ?: @"<nil>",
            (unsigned long)pbPNGAfter.length, actualInputText]];
    [chatInput resignFirstResponder];
    [self.window endEditing:YES];
    self.window.rootViewController = previous;
    settings.testMode = savedTestMode;
    settings.autoFillNotice = savedAutoFill;

    // 3. 悬浮球键盘动态避让验收（模拟 336pt 键盘 -> maxY <= screenH - 336 - 68；收起 -> 回弹原位）
    [WXRepurchaseBall start];
    CGRect screenBounds = [UIScreen mainScreen].bounds;
    CGFloat screenH = CGRectGetHeight(screenBounds);
    CGFloat screenW = CGRectGetWidth(screenBounds);
    NSDictionary *hideInfo = @{
        UIKeyboardFrameEndUserInfoKey: [NSValue valueWithCGRect:CGRectMake(0, screenH, screenW, 0)],
        UIKeyboardAnimationDurationUserInfoKey: @0.0,
        UIKeyboardAnimationCurveUserInfoKey: @(UIViewAnimationCurveEaseInOut)
    };
    [NSNotificationCenter.defaultCenter postNotificationName:UIKeyboardWillHideNotification object:nil userInfo:hideInfo];
    CGRect ballBefore = [WXRepurchaseBall currentBallFrame];
    CGRect kbRect = CGRectMake(0, screenH - 336.0, screenW, 336.0);
    NSDictionary *showInfo = @{
        UIKeyboardFrameEndUserInfoKey: [NSValue valueWithCGRect:kbRect],
        UIKeyboardAnimationDurationUserInfoKey: @0.0,
        UIKeyboardAnimationCurveUserInfoKey: @(UIViewAnimationCurveEaseInOut)
    };
    [NSNotificationCenter.defaultCenter postNotificationName:UIKeyboardWillChangeFrameNotification object:nil userInfo:showInfo];
    CGRect ballDuring = [WXRepurchaseBall currentBallFrame];
    [NSNotificationCenter.defaultCenter postNotificationName:UIKeyboardWillHideNotification object:nil userInfo:hideInfo];
    CGRect ballAfter = [WXRepurchaseBall currentBallFrame];
    CGFloat allowedMaxY = screenH - 336.0 - 68.0;
    BOOL ballAvoided = !CGRectIsEmpty(ballBefore) &&
        CGRectGetMaxY(ballDuring) <= allowedMaxY + 0.5 &&
        fabs(CGRectGetMidY(ballAfter) - CGRectGetMidY(ballBefore)) <= 1.0;
    [self check:ballAvoided
        message:[NSString stringWithFormat:@"Stage A ball keyboard avoidance failed (screenH=%.1f before=%@ during=%@ after=%@ limitMaxY=%.1f)",
            screenH, NSStringFromCGRect(ballBefore), NSStringFromCGRect(ballDuring), NSStringFromCGRect(ballAfter), allowedMaxY]];
    if (done) done();
}

- (void)captureSalesOrderDrawer {
    [self recordStage:@"Present the sales order tab in a single chat"];
    BaseMsgContentViewController *chat = [BaseMsgContentViewController new];
    chat.contact = [SmokeChatContact new];
    chat.contact.userName = @"smoke-sales-customer";
    chat.view.backgroundColor = UIColor.systemBackgroundColor;
    UIViewController *previous = self.window.rootViewController;
    self.window.rootViewController = [[UINavigationController alloc] initWithRootViewController:chat];
    UIViewController *drawer = [NSClassFromString(@"WXChatQuickDrawerVC") new];
    [drawer setValue:chat.contact.userName forKey:@"rawWxid"];
    [drawer setValue:chat.contact.userName forKey:@"lockedChatWxid"];
    [drawer setValue:chat.contact.userName forKey:@"resolvedWxid"];
    [drawer setValue:@"隔离订单测试客户" forKey:@"customerName"];
    [drawer setValue:chat forKey:@"chatPresenter"];
    drawer.modalPresentationStyle = UIModalPresentationOverFullScreen;
    if (!drawer) {
        [self check:NO message:@"The actual single-chat drawer could not be loaded"];
        [self finalizeSalesOrderReport];
        return;
    }
    [chat presentViewController:drawer animated:NO completion:^{
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.45 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            NSDictionary *fixture = @{@"sales-order-product":@"烟测面料", @"sales-order-spec":@"白色", @"sales-order-height":@"2.8",
                @"sales-order-meters":@"38＋42.5 25+", @"sales-order-price":@"28.00"};
            for (NSString *identifier in fixture) {
                UITextField *field = (UITextField *)ViewWithIdentifier(drawer.view, identifier);
                if ([field isKindOfClass:UITextField.class]) {
                    field.text = fixture[identifier];
                    [field sendActionsForControlEvents:UIControlEventEditingChanged];
                }
            }
            [drawer.view layoutIfNeeded];
            UIButton *submit = (UIButton *)ViewWithIdentifier(drawer.view, @"sales-order-submit");
            UILabel *summary = (UILabel *)ViewWithIdentifier(drawer.view, @"sales-order-summary");
            UILabel *pieceBadge = (UILabel *)ViewWithIdentifier(drawer.view, @"sales-order-piece-badge");
            [self check:[submit.currentTitle isEqual:@"订单预览"] && summary.window != nil &&
                [pieceBadge.text containsString:@"3匹"] && [pieceBadge.text containsString:@"105.5米"]
                message:@"The sales order tab was absent or failed fullwidth yardage badge in single-chat drawer"];

            WXUIBentoMetricView *available = (WXUIBentoMetricView *)ViewWithIdentifier(drawer.view, @"sales-order-available-points");
            UILabel *debt = (UILabel *)ViewWithIdentifier(drawer.view, @"sales-order-debt");
            BOOL signedBalance = [WXPointsStore.sharedStore pointsForWxid:chat.contact.userName] == -100;
            BOOL split = [available isKindOfClass:WXUIBentoMetricView.class] &&
                [available.accessibilityLabel isEqualToString:@"可用积分 0 分"] && available.window &&
                !debt.hidden && [debt.text isEqualToString:@"待冲抵欠分 100 分"] && debt.window;
            [self check:signedBalance && split message:@"The drawer did not split -100 into zero available points and 100 debt points"];
            [self recordStage:[NSString stringWithFormat:@"Drawer signed balance -100 (%@, %@) %@",
                available.accessibilityLabel, debt.text, signedBalance && split ? @"PASS" : @"FAIL"]];
            [self savePreview:@"33-sales-order-drawer"];
            [drawer dismissViewControllerAnimated:NO completion:^{
                self.window.rootViewController = previous;
                [self verifyDualChannelAndBallKeyboardAvoidance:^{
                    [self captureStageAMultiDrawer];
                }];
            }];
        });
    }];
}

static CGFloat WXSmokeRelativeLuminance(UIColor *color, UITraitCollection *traits) {
    CGFloat r=0,g=0,b=0,a=0;
    [[color resolvedColorWithTraitCollection:traits] getRed:&r green:&g blue:&b alpha:&a];
    CGFloat (^linear)(CGFloat) = ^CGFloat(CGFloat c) { return c <= 0.04045 ? c/12.92 : pow((c+0.055)/1.055, 2.4); };
    return 0.2126*linear(r)+0.7152*linear(g)+0.0722*linear(b);
}

- (void)verifyDrawerGeometry:(UIViewController *)drawer {
    UIView *root = drawer.view;
    UIScrollView *scroll = (UIScrollView *)ViewWithIdentifier(root,@"sales-drawer-form-scroll");
    UIView *header = ViewWithIdentifier(root,@"sales-drawer-fixed-header");
    UIView *footer = ViewWithIdentifier(root,@"sales-drawer-fixed-footer");
    CGRect top = [header convertRect:header.bounds toView:root], bottom = [footer convertRect:footer.bounds toView:root];
    [root layoutIfNeeded];
    [scroll setContentOffset:CGPointMake(0,MIN(60,MAX(0,scroll.contentSize.height-scroll.bounds.size.height))) animated:NO];
    [self check:scroll && header && footer && CGRectContainsRect(root.bounds,top) &&
        CGRectContainsRect(root.bounds,bottom) && !CGRectIntersectsRect(top,bottom) &&
        CGRectEqualToRect(top,[header convertRect:header.bounds toView:root]) &&
        CGRectEqualToRect(bottom,[footer convertRect:footer.bounds toView:root])
        message:@"Stage A fixed regions moved or clipped during form scroll"];
    [scroll setContentOffset:CGPointZero animated:NO];

    NSArray *fields = @[@"product",@"height",@"spec",@"meters",@"price",@"remark",@"freight"];
    for (NSString *name in fields) {
        UITextField *field = (UITextField *)ViewWithIdentifier(root,[@"sales-order-" stringByAppendingString:name]);
        NSString *before = field.text ?: @"";
        BOOL text = [@[@"product",@"spec",@"remark"] containsObject:name];
        field.text = text ? @"中文拼音录入预览加长字段中文字显示测试" :
            ([name isEqual:@"meters"] ? @"38+42.5+25+15.25+29.01+30.50+10.01" : @"100.10");
        [field sendActionsForControlEvents:UIControlEventEditingChanged];
        [root layoutIfNeeded];
        UIView *neighbor = [name isEqual:@"product"] ? ViewWithIdentifier(root,@"sales-order-catalog") :
            ([name isEqual:@"meters"] ? ViewWithIdentifier(root,@"sales-order-piece-badge") :
            ([name isEqual:@"freight"] ? ViewWithIdentifier(root,@"sales-order-freight-fill") : nil));
        BOOL exclusive = !neighbor || neighbor.hidden ||
            !CGRectIntersectsRect([field convertRect:field.bounds toView:root],[neighbor convertRect:neighbor.bounds toView:root]);
        BOOL contrast = YES;
        for (NSNumber *style in @[@(UIUserInterfaceStyleLight),@(UIUserInterfaceStyleDark)]) {
            UITraitCollection *traits = [UITraitCollection traitCollectionWithUserInterfaceStyle:style.integerValue];
            CGFloat fg = WXSmokeRelativeLuminance(field.textColor,traits), bg = WXSmokeRelativeLuminance(WXUISecondarySurface(),traits);
            contrast &= (MAX(fg,bg)+0.05)/(MIN(fg,bg)+0.05) >= 4.5;
        }
        UIView *box = field.superview;
        while (box && box != root && box.layer.cornerRadius < 9.5) box = box.superview;
        BOOL containerOK = (box && box != root && box.bounds.size.height >= 35.5 && box.bounds.size.height <= 46.0);
        [self check:field && field.bounds.size.height >= 28 && containerOK && exclusive && contrast && !field.adjustsFontSizeToFitWidth
            message:[@"Stage A input size, contrast or overlap failed for " stringByAppendingString:name]];
        BOOL focused = [field becomeFirstResponder];
        CGRect kb = CGRectMake(0,CGRectGetHeight(root.bounds)-214,CGRectGetWidth(root.bounds),214);
        CGRect screenKB = [root convertRect:kb toCoordinateSpace:root.window.screen.coordinateSpace];
        NSDictionary *keyboard = @{UIKeyboardFrameEndUserInfoKey:[NSValue valueWithCGRect:screenKB],UIKeyboardAnimationDurationUserInfoKey:@0};
        [NSNotificationCenter.defaultCenter postNotificationName:UIKeyboardWillChangeFrameNotification object:nil userInfo:keyboard];
        [root layoutIfNeeded];
        CGRect frame = [field convertRect:field.bounds toView:root];
        CGRect visible = [scroll convertRect:scroll.bounds toView:root];
        [self check:focused && CGRectGetMaxY(frame) <= CGRectGetMinY(kb)-15 &&
            CGRectGetMinY(frame) >= CGRectGetMinY(visible)-1 && CGRectGetMaxY(frame) <= CGRectGetMaxY(visible)+1
            message:[NSString stringWithFormat:@"Stage A keyboard obscured %@ (field %@, viewport %@)",name,
                NSStringFromCGRect(frame),NSStringFromCGRect(visible)]];
        [field resignFirstResponder];
        [NSNotificationCenter.defaultCenter postNotificationName:UIKeyboardWillHideNotification object:nil userInfo:keyboard];
        field.text = before;
        [field sendActionsForControlEvents:UIControlEventEditingChanged];
    }
}

- (void)captureStageAMultiDrawer {
    [self recordStage:@"Capture Stage A grouped order drawer and validate inputs"];
    NSString *customer = @"smoke-stagea-freight";
    WXSalesOrderDraft *draft = [WXSalesOrderDraft draftForCustomer:customer];
    draft.savedItems = [self stageAFabrics]; draft.freight = @"20.00"; draft.remark = @"顺丰到付";
    BaseMsgContentViewController *chat = [BaseMsgContentViewController new];
    chat.contact = [SmokeChatContact new]; chat.contact.userName = customer;
    chat.view.backgroundColor = UIColor.systemBackgroundColor;
    UIViewController *previous = self.window.rootViewController;
    self.window.rootViewController = [[UINavigationController alloc] initWithRootViewController:chat];
    UIViewController *drawer = [NSClassFromString(@"WXChatQuickDrawerVC") new];
    [drawer setValue:customer forKey:@"rawWxid"];
    [drawer setValue:customer forKey:@"lockedChatWxid"];
    [drawer setValue:customer forKey:@"resolvedWxid"];
    [drawer setValue:@"阶段A多款烟测" forKey:@"customerName"];
    [drawer setValue:chat forKey:@"chatPresenter"];
    drawer.modalPresentationStyle = UIModalPresentationOverFullScreen;
    NSData *freightSnapshotBeforeDrawer = [NSData dataWithContentsOfFile:WXFreightStore.shared.storeFilePath];
    [chat presentViewController:drawer animated:NO completion:^{
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.45*NSEC_PER_SEC)),dispatch_get_main_queue(), ^{
            [drawer.view layoutIfNeeded];
            UIView *groups = ViewWithIdentifier(drawer.view,@"sales-order-added-products");
            UILabel *warning = (UILabel *)ViewWithIdentifier(drawer.view,@"sales-order-freight-warning");
            UILabel *summary = (UILabel *)ViewWithIdentifier(drawer.view,@"sales-order-summary");
            NSData *freightSnapshotInDrawer = [NSData dataWithContentsOfFile:WXFreightStore.shared.storeFilePath];
            [self check:groups.window && !groups.hidden && [warning.text containsString:@"25 天"] &&
                [summary.text containsString:@"¥1548.00"] && [summary.text containsString:@"抵扣¥20.00"] &&
                [freightSnapshotBeforeDrawer isEqual:freightSnapshotInDrawer]
                message:@"Stage A grouped drawer did not preserve freight deduction, warning, or read-only freight file"];
            [self savePreview:@"37-sales-order-multi-drawer"];
            UIScrollView *scroll = (UIScrollView *)ViewWithIdentifier(drawer.view,@"sales-drawer-form-scroll");
            [scroll scrollRectToVisible:[warning convertRect:warning.bounds toView:scroll] animated:NO];
            [self savePreview:@"38-sales-order-freight-warning"];
            [self verifyDrawerGeometry:drawer];
            [drawer dismissViewControllerAnimated:NO completion:^{
                self.window.rootViewController = previous;
                [WXSalesOrderDraft clearDraftForCustomer:customer];
                [self finalizeSalesOrderReport];
            }];
        });
    }];
}

- (void)finalizeSalesOrderReport {
    [self recordStage:@"Write the final functional report"];
    NSString *report = self.failures.count ? [self.failures componentsJoinedByString:@"\n"] : @"PASS";
    NSString *reportPath = [NSHomeDirectory() stringByAppendingPathComponent:@"Documents/member-center-smoke.txt"];
    [report writeToFile:reportPath atomically:YES encoding:NSUTF8StringEncoding error:nil];
}

- (void)verifyReturningCustomerHistory {
    NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:@"smoke-cloud-ledger"];
    [NSFileManager.defaultManager removeItemAtPath:dir error:nil];
    SmokeCloudPointsStore *store = [SmokeCloudPointsStore new];
    NSString *scope = [WXSyncService sha256HexString:@"fixture-history"];
    NSString *key = @"fixture-returning";
    NSNumber *stamp = @((long long)NSDate.date.timeIntervalSince1970);
    NSDictionary *(^event)(NSInteger, NSString *, NSInteger, NSInteger, NSString *) =
        ^NSDictionary *(NSInteger i, NSString *kind, NSInteger delta, NSInteger meters, NSString *rep) {
            return @{@"id":@(i), @"record_id":@(i).stringValue, @"wxid":key, @"kind":kind,
                     @"delta":@(delta), @"meters":@(meters), @"rep":rep, @"created_at":stamp, @"note":@""};
        };
    NSDictionary *old = event(1, @"purchase", 100, 100, @"phone");
    NSDictionary *debit = event(2, @"redeem", -50, 0, @"mall");
    NSDictionary *prize = event(3, @"credit", 20, 0, @"mall");
    NSDictionary *next = event(4, @"purchase", 60, 60, @"phone");
    NSDictionary *history = @{@"wxid":key, @"points":@130, @"meters":@160, @"events":@[old,debit,prize,next]};
    NSUInteger added = 0;
    [self check:[store applyCloudPage:@[old] scope:scope fromCursor:0 throughCursor:1 applied:NULL error:nil] &&
        [store deleteWxid:key] &&
        [store applyCloudPage:@[debit,prize] scope:scope fromCursor:1 throughCursor:3 applied:&added error:nil] &&
        added == 0 && ![[store allWxidsSortedByPoints] containsObject:key] &&
        [store restoreCustomerHistory:history scope:scope added:NULL error:nil] &&
        ![[store allWxidsSortedByPoints] containsObject:key] message:@"A lottery or stale reply recreated a deleted account"];
    // A fresh order has reached the server. The old debit was seen while the account was absent.
    [self check:[store applyCloudPage:@[next] scope:scope fromCursor:3 throughCursor:4 applied:NULL error:nil] &&
        [[store customersNeedingHistory] containsObject:key] message:@"Returning customer not eligible for history"];
    NSMutableDictionary *bad = [history mutableCopy];
    bad[@"points"] = @999;
    [self check:![store restoreCustomerHistory:bad scope:scope added:NULL error:nil] &&
        [store pointsForWxid:key] == 60 && [store restoreCustomerHistory:history scope:scope added:&added error:nil] &&
        added == 3 && [store pointsForWxid:key] == 130 && [store metersForWxid:key] == 160 &&
        [store redemptionCountForWxid:key] == 1 && [store allSyncEvents].count == 0 &&
        [[store ledgerSummaryForMonth:NSDate.date][@"monthlyNetPoints"] integerValue] == 130
        message:@"Rejoining customer history duplicated or omitted active rows"];
    store = [SmokeCloudPointsStore new];
    [self check:[store restoreCustomerHistory:history scope:scope added:&added error:nil] && added == 0 &&
        [store pointsForWxid:key] == 130 && [store.cloudCheckpoints[scope] integerValue] == 4 &&
        [store recordsForWxid:key limit:10].count == 4 message:@"Relaunch replayed restored history"];

    // Older versions kept only a prize and a subsequent debit, with no purchase.
    NSString *ledger = [[store dataDirectory] stringByAppendingPathComponent:kWXDataPlistName];
    NSMutableDictionary *damaged = [[NSDictionary dictionaryWithContentsOfFile:ledger][key] mutableCopy];
    [damaged removeObjectForKey:@"historyChecked"];
    damaged[@"points"] = @(-30);
    damaged[@"meters"] = @0;
    damaged[@"records"] = [damaged[@"records"] filteredArrayUsingPredicate:
        [NSPredicate predicateWithBlock:^BOOL(NSDictionary *r, NSDictionary *bindings) {
            return [r[@"meters"] integerValue] == 0;
        }]];
    [self check:[@{key:damaged} writeToFile:ledger atomically:YES] message:@"Cannot stage orphan account"];
    store = [SmokeCloudPointsStore new];
    [self check:[store pointsForWxid:key] == -30 &&
        [store restoreCustomerHistory:history scope:scope added:&added error:nil] && added == 2 &&
        [store pointsForWxid:key] == 130 && [store metersForWxid:key] == 160 &&
        [[store ledgerSummaryForMonth:NSDate.date][@"monthlyNetPoints"] integerValue] == 130
        message:@"An older negative-only account could not recover the original purchases"];
}

- (void)verifyCloudAndFreightTransactions {
    [self recordStage:@"Cloud idempotency and combined freight transactions"];
    [self verifyReturningCustomerHistory];
    NSString *smokeCloudDir = [NSTemporaryDirectory() stringByAppendingPathComponent:@"smoke-cloud-ledger"];
    [NSFileManager.defaultManager removeItemAtPath:smokeCloudDir error:nil];
    SmokeCloudPointsStore *cloud = [SmokeCloudPointsStore new];
    NSString *customer = @"fixture-transaction-customer";
    NSString *scope = [WXSyncService sha256HexString:@"fixture-cloud-scope"];
    NSMutableArray *events = [NSMutableArray array];
    for (NSInteger index = 1; index <= 501; index++) {
        [events addObject:@{@"record_id":[NSString stringWithFormat:@"fixture-cloud-%ld", (long)index],
            @"id":@(index), @"wxid":customer, @"delta":@1, @"kind":@"reward", @"created_at":@(1700000000 + index)}];
    }
    NSUInteger applied = 0;
    BOOL saved = [cloud applyCloudPage:events scope:scope fromCursor:0 throughCursor:501 applied:&applied error:nil];
    [self check:saved && applied == 501 && [cloud pointsForWxid:customer] == 501 &&
        [cloud.cloudCheckpoints[scope] integerValue] == 501 message:@"Cloud page and cursor did not commit together"];
    // Simulate the oldest cloud record already living in the archive while its ID remains in the durable dedup set.
    NSString *ledgerPath = [[cloud dataDirectory] stringByAppendingPathComponent:kWXDataPlistName];
    NSMutableDictionary *ledger = [[NSDictionary dictionaryWithContentsOfFile:ledgerPath] mutableCopy];
    NSMutableDictionary *bucket = [ledger[customer] mutableCopy];
    NSMutableArray *records = [bucket[@"records"] mutableCopy];
    if (records.count == 501) [records removeLastObject];
    bucket[@"records"] = records;
    ledger[customer] = bucket;
    [self check:records.count == 500 && [ledger writeToFile:ledgerPath atomically:YES]
        message:@"Could not prepare the archived cloud record fixture"];
    cloud = [SmokeCloudPointsStore new];
    NSMutableDictionary *replayed = [events.firstObject mutableCopy];
    replayed[@"id"] = @502;
    BOOL replay = [cloud applyCloudPage:@[replayed] scope:scope fromCursor:501 throughCursor:502 applied:&applied error:nil];
    BOOL badPage = [cloud applyCloudPage:@[@{@"id":@503}] scope:scope fromCursor:502 throughCursor:503 applied:nil error:nil];
    [self check:replay && !badPage && applied == 0 && [cloud pointsForWxid:customer] == 501 &&
        [cloud.cloudCheckpoints[scope] integerValue] == 502 message:@"Duplicate or invalid cloud page changed the ledger or cursor"];

    // 域名迁移游标重绑测试：切换新 scope 后未重置前被拦截；执行 resetCloudCheckpointsForSourceRebind 后绑定新 scope，且已见 ID 去重不重复入账
    NSString *migratedScope = [WXSyncService sha256HexString:@"https://zyibo.cn/api/v1|cloud"];
    NSError *mismatchErr = nil;
    BOOL blockedBeforeRebind = ![cloud applyCloudPage:@[replayed] scope:migratedScope fromCursor:0 throughCursor:502 applied:&applied error:&mismatchErr];
    NSError *rebindErr = nil;
    BOOL reboundOK = [cloud resetCloudCheckpointsForSourceRebind:&rebindErr];
    NSUInteger rebindApplied = 99;
    BOOL pulledOnNewDomain = [cloud applyCloudPage:@[replayed] scope:migratedScope fromCursor:0 throughCursor:502 applied:&rebindApplied error:nil];
    BOOL restoredOrigScope = [cloud resetCloudCheckpointsForSourceRebind:nil] &&
        [cloud applyCloudPage:@[replayed] scope:scope fromCursor:0 throughCursor:502 applied:nil error:nil];
    [self check:blockedBeforeRebind && mismatchErr != nil && reboundOK && !rebindErr &&
        pulledOnNewDomain && rebindApplied == 0 && [cloud pointsForWxid:customer] == 501 &&
        [cloud.cloudCheckpoints[scope] integerValue] == 502 && restoredOrigScope
        message:@"Domain migration pull cursor rebind failed or duplicated seen cloud records"];

    // Isolate shared sync outbox while exercising SmokeCloudPointsStore backup/restore safeguards, then restore it afterward.
    NSString *outboxPath = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/WeChatPoints/sync_outbox.plist"];
    (void)[WXSyncService.sharedService pendingCount];
    NSData *savedOutboxData = [NSData dataWithContentsOfFile:outboxPath];
    [WXSyncService.sharedService clearOutbox];
    (void)[WXSyncService.sharedService pendingCount];

    // 成对断言 1：已同步同水位下删改后成功恢复备份（本地 v2 备份与 .wxbackup 全量包均允许恢复并并集保留去重集合与水位）
    NSString *editableCustomer = @"fixture-synced-restore-customer";
    NSUInteger prepApplied = 0;
    BOOL prep503 = [cloud applyCloudPage:@[@{@"record_id":@"fixture-cloud-503", @"id":@503, @"wxid":editableCustomer,
        @"delta":@80, @"kind":@"reward", @"created_at":@1700000550}] scope:scope fromCursor:502 throughCursor:503
        applied:&prepApplied error:nil];
    [cloud setAlias:@"原主客户备注" forWxid:customer];
    [cloud setAlias:@"同水位待恢复客户" forWxid:editableCustomer];
    [cloud flush];
    NSError *syncExportErr = nil;
    NSString *syncPassword = @"fixture-sync-pass-123";
    NSString *syncPkgPath = [cloud exportFullBackupPackageWithPassword:syncPassword error:&syncExportErr];
    [self check:prep503 && prepApplied == 1 && syncPkgPath.length > 0 && !syncExportErr
        message:[NSString stringWithFormat:@"Could not export synced watermark snapshot: %@", syncExportErr.localizedDescription]];

    BOOL deletedAt503 = [cloud deleteWxid:editableCustomer];
    NSString *sameWatermarkBackup = [cloud backupFiles].firstObject;
    [cloud setAlias:@"误改备注" forWxid:customer];
    [cloud flush];

    // 离线待同步队列（普通 outbox / 组合事务队列）与损坏元数据文件均须拦截恢复
    NSDictionary *pendingOutbox = @{@"events":@[@{@"record_id":@"fixture-outbox-1", @"wxid":customer, @"delta":@10}],
        @"claimCodes":@[], @"links":@[], @"merges":@[]};
    [pendingOutbox writeToFile:outboxPath atomically:YES];
    BOOL blockedByOutboxV2 = ![cloud restoreFromBackup:sameWatermarkBackup];
    BOOL blockedByOutboxPkg = syncPkgPath.length &&
        ![cloud importFullBackupPackageFromURL:[NSURL fileURLWithPath:syncPkgPath] password:syncPassword error:nil];
    [@"corrupt-outbox" writeToFile:outboxPath atomically:YES encoding:NSUTF8StringEncoding error:nil];
    BOOL blockedByCorruptOutbox = ![cloud restoreFromBackup:sameWatermarkBackup] &&
        (!syncPkgPath.length || ![cloud importFullBackupPackageFromURL:[NSURL fileURLWithPath:syncPkgPath] password:syncPassword error:nil]);
    [@{@"unexpectedKey":@[]} writeToFile:outboxPath atomically:YES];
    BOOL blockedByUnknownOutboxDict = ![cloud restoreFromBackup:sameWatermarkBackup] &&
        (!syncPkgPath.length || ![cloud importFullBackupPackageFromURL:[NSURL fileURLWithPath:syncPkgPath] password:syncPassword error:nil]);
    [WXSyncService.sharedService clearOutbox];
    (void)[WXSyncService.sharedService pendingCount];

    NSDictionary *pendingTxn = @{@"fixture-txn-1":@{@"record_id":@"fixture-txn-1", @"wxid":customer, @"delta":@10}};
    [pendingTxn writeToFile:[cloud transactionSyncPath] atomically:YES];
    BOOL blockedByTxn = ![cloud restoreFromBackup:sameWatermarkBackup] &&
        (!syncPkgPath.length || ![cloud importFullBackupPackageFromURL:[NSURL fileURLWithPath:syncPkgPath] password:syncPassword error:nil]);
    [@"corrupt-txn" writeToFile:[cloud transactionSyncPath] atomically:YES encoding:NSUTF8StringEncoding error:nil];
    BOOL blockedByCorruptTxn = ![cloud restoreFromBackup:sameWatermarkBackup] &&
        (!syncPkgPath.length || ![cloud importFullBackupPackageFromURL:[NSURL fileURLWithPath:syncPkgPath] password:syncPassword error:nil]);
    [NSFileManager.defaultManager removeItemAtPath:[cloud transactionSyncPath] error:nil];

    for (NSString *metaPath in @[[cloud cloudSeenPath], [cloud cloudCheckpointPath]]) {
        NSData *origMeta = [NSData dataWithContentsOfFile:metaPath];
        [@"corrupt-meta" writeToFile:metaPath atomically:YES encoding:NSUTF8StringEncoding error:nil];
        BOOL blockedCorruptMeta = ![cloud restoreFromBackup:sameWatermarkBackup] &&
            (!syncPkgPath.length || ![cloud importFullBackupPackageFromURL:[NSURL fileURLWithPath:syncPkgPath] password:syncPassword error:nil]);
        if (origMeta) [origMeta writeToFile:metaPath atomically:YES];
        else [NSFileManager.defaultManager removeItemAtPath:metaPath error:nil];
        [self check:blockedCorruptMeta message:@"Corrupted seen or checkpoint plist did not block backup restore"];
    }
    [self check:blockedByOutboxV2 && blockedByOutboxPkg && blockedByCorruptOutbox &&
        blockedByUnknownOutboxDict && blockedByTxn && blockedByCorruptTxn
        message:@"Offline pending outbox/transaction queue or corrupted queue file did not block restore"];

    BOOL restoredLocalSame = deletedAt503 && sameWatermarkBackup.length && [cloud restoreFromBackup:sameWatermarkBackup];
    [self check:restoredLocalSame && [cloud pointsForWxid:editableCustomer] == 80 &&
        [cloud pointsForWxid:customer] == 501 && [[cloud aliasForWxid:customer] isEqualToString:@"原主客户备注"] &&
        [cloud.cloudCheckpoints[scope] integerValue] == 503 &&
        [cloud hasSeenCloudRecordID:@"fixture-cloud-1"] && [cloud hasSeenCloudRecordID:@"fixture-cloud-503"]
        message:@"已同步同水位下删改后本地 v2 备份恢复失败或丢失云端水位/去重记录"];

    [cloud deleteWxid:editableCustomer];
    [cloud setAlias:@"二次误改备注" forWxid:customer];
    [cloud flush];
    NSError *sameImportErr = nil;
    BOOL restoredPkgSame = syncPkgPath.length &&
        [cloud importFullBackupPackageFromURL:[NSURL fileURLWithPath:syncPkgPath] password:syncPassword error:&sameImportErr];
    [self check:restoredPkgSame && !sameImportErr && [cloud pointsForWxid:editableCustomer] == 80 &&
        [cloud pointsForWxid:customer] == 501 && [[cloud aliasForWxid:customer] isEqualToString:@"原主客户备注"] &&
        [cloud.cloudCheckpoints[scope] integerValue] == 503 &&
        [cloud hasSeenCloudRecordID:@"fixture-cloud-1"] && [cloud hasSeenCloudRecordID:@"fixture-cloud-503"]
        message:[NSString stringWithFormat:@"已同步同水位下删改后全量包恢复失败: %@", sameImportErr.localizedDescription]];

    // 全量包恢复不得覆盖导出后单独发生的运费补贴流水（即使积分账本与云端游标/去重集合均未变）
    NSString *freightOnlyCustomer = @"fixture-standalone-freight-after-export";
    NSDate *freightTestAt = NSDate.date;
    [WXFreightStore.shared apply:@"grant" cents:600 customer:freightOnlyCustomer expiresAt:nil source:@"smoke"
        note:@"前置补贴" operation:@"fixture-freight-grant-before" batch:nil at:freightTestAt];
    NSString *beforeDebitPkg = [cloud exportFullBackupPackageWithPassword:syncPassword error:nil];
    [WXFreightStore.shared apply:@"debit" cents:250 customer:freightOnlyCustomer expiresAt:nil source:@"smoke"
        note:@"导出后独立扣减" operation:@"fixture-freight-debit-after" batch:nil at:freightTestAt];
    NSError *freightNewerErr = nil;
    BOOL blockedNewerFreightPkg = beforeDebitPkg.length &&
        ![cloud importFullBackupPackageFromURL:[NSURL fileURLWithPath:beforeDebitPkg] password:syncPassword error:&freightNewerErr];
    [self check:blockedNewerFreightPkg && freightNewerErr != nil &&
        [[WXFreightStore.shared summaryForCustomer:freightOnlyCustomer at:freightTestAt][@"balance"] integerValue] == 350
        message:@"Full backup restore erased a newer standalone freight debit"];
    if (beforeDebitPkg.length) [NSFileManager.defaultManager removeItemAtPath:beforeDebitPkg.stringByDeletingLastPathComponent error:nil];

    // 成对断言 2a：仅游标推进（重复云端事件使账本与 seen 集合均不变，仅游标 503 -> 504）也必须独立拦截旧快照
    NSUInteger cursorOnlyApplied = 0;
    BOOL advancedCursorOnly = [cloud applyCloudPage:@[@{@"record_id":@"fixture-cloud-503", @"id":@504, @"wxid":editableCustomer,
        @"delta":@80, @"kind":@"reward", @"created_at":@1700000550}] scope:scope fromCursor:503 throughCursor:504
        applied:&cursorOnlyApplied error:nil];
    NSError *cursorOnlyImportErr = nil;
    BOOL blockedCursorOnlyLocal = ![cloud restoreFromBackup:sameWatermarkBackup];
    BOOL blockedCursorOnlyPkg = syncPkgPath.length &&
        ![cloud importFullBackupPackageFromURL:[NSURL fileURLWithPath:syncPkgPath] password:syncPassword error:&cursorOnlyImportErr];
    [self check:advancedCursorOnly && cursorOnlyApplied == 0 && blockedCursorOnlyLocal && blockedCursorOnlyPkg &&
        cursorOnlyImportErr != nil && [cloud.cloudCheckpoints[scope] integerValue] == 504
        message:@"游标单独领先（账本与去重集合未变）时未独立拦截旧快照"];

    // 成对断言 2b：同游标（504 == 504）下多出新的已见云端 ID（账本与游标未变）也必须独立拦截旧快照
    NSString *pkg504Path = [cloud exportFullBackupPackageWithPassword:syncPassword error:nil];
    [cloud setAlias:@"临时占位" forWxid:@"fixture-temp-504"];
    [cloud flush];
    [cloud deleteWxid:@"fixture-temp-504"];
    NSString *backup504 = [cloud backupFiles].firstObject;
    [cloud applyCloudEvents:@[@{@"record_id":@"fixture-unscoped-seen-extra", @"wxid":@"fixture-nonexistent-orphan",
        @"delta":@(-5), @"kind":@"redeem", @"created_at":@1700000601}]];
    NSError *extraSeenErr = nil;
    BOOL blockedExtraSeenLocal = backup504.length && ![cloud restoreFromBackup:backup504];
    BOOL blockedExtraSeenPkg = pkg504Path.length &&
        ![cloud importFullBackupPackageFromURL:[NSURL fileURLWithPath:pkg504Path] password:syncPassword error:&extraSeenErr];
    [self check:[cloud hasSeenCloudRecordID:@"fixture-unscoped-seen-extra"] &&
        [cloud.cloudCheckpoints[scope] integerValue] == 504 && blockedExtraSeenLocal && blockedExtraSeenPkg && extraSeenErr != nil
        message:@"同游标但当前去重集合包含新云端记录时未拦截旧快照"];

    // 清空数据后仅允许恢复清空前自动生成的最新快照（旧快照仍被拦截）
    BOOL clearedCloud = [cloud clearAllData];
    [WXSyncService.sharedService clearOutbox];
    (void)[WXSyncService.sharedService pendingCount];
    NSString *preClearBackup = [cloud backupFiles].firstObject;
    BOOL blockedOlderAfterClear = ![cloud restoreFromBackup:sameWatermarkBackup];
    BOOL restoredPreClear = clearedCloud && preClearBackup.length && [cloud restoreFromBackup:preClearBackup];
    [self check:clearedCloud && blockedOlderAfterClear && restoredPreClear &&
        [cloud pointsForWxid:customer] == 501 && [cloud pointsForWxid:editableCustomer] == 80 &&
        [cloud.cloudCheckpoints[scope] integerValue] == 504
        message:@"clearAllData pre-clear v2 backup recovery failed or allowed stale pre-clear snapshot"];

    // 成对断言 2c：仅含无游标云端历史（seen-only，cloudCheckpoints 为空）的账本在新增本地订单后同样拦截旧快照覆盖
    NSString *seenOnlyDir = [NSTemporaryDirectory() stringByAppendingPathComponent:@"smoke-cloud-ledger"];
    [NSFileManager.defaultManager removeItemAtPath:seenOnlyDir error:nil];
    SmokeCloudPointsStore *seenOnlyStore = [SmokeCloudPointsStore new];
    [seenOnlyStore addDelta:50 meters:50 forWxid:editableCustomer note:@"基础单" raw:@"#下单50米" kind:WXMemberPurchaseKind error:nil];
    [seenOnlyStore applyCloudEvents:@[@{@"record_id":@"fixture-seen-only-1", @"wxid":editableCustomer,
        @"delta":@(-10), @"kind":@"redeem", @"created_at":@1700000700}]];
    [WXSyncService.sharedService clearOutbox];
    (void)[WXSyncService.sharedService pendingCount];
    NSString *seenOnlyPkg = [seenOnlyStore exportFullBackupPackageWithPassword:syncPassword error:nil];
    [seenOnlyStore setAlias:@"占位" forWxid:@"fixture-seen-temp"];
    [seenOnlyStore flush];
    [seenOnlyStore deleteWxid:@"fixture-seen-temp"];
    NSString *seenOnlyV2 = [seenOnlyStore backupFiles].firstObject;
    [seenOnlyStore addDelta:25 meters:25 forWxid:editableCustomer note:@"备份后新单" raw:@"#下单25米" kind:WXMemberPurchaseKind error:nil];
    [WXSyncService.sharedService clearOutbox];
    (void)[WXSyncService.sharedService pendingCount];
    NSError *seenOnlyImportErr = nil;
    BOOL blockedSeenOnlyV2 = seenOnlyV2.length && ![seenOnlyStore restoreFromBackup:seenOnlyV2];
    BOOL blockedSeenOnlyPkg = seenOnlyPkg.length &&
        ![seenOnlyStore importFullBackupPackageFromURL:[NSURL fileURLWithPath:seenOnlyPkg] password:syncPassword error:&seenOnlyImportErr];
    [self check:!seenOnlyStore.cloudCheckpoints.count && [seenOnlyStore pointsForWxid:editableCustomer] == 65 &&
        blockedSeenOnlyV2 && blockedSeenOnlyPkg && seenOnlyImportErr != nil
        message:@"Seen-only ledger with post-backup local order did not block older snapshot restore"];

    // Seen-only 账本执行 clearAllData 后，同样必须拒绝更早的 seenOnlyV2 旧快照，仅允许恢复清空前精确快照
    BOOL clearedSeenOnly = [seenOnlyStore clearAllData];
    [WXSyncService.sharedService clearOutbox];
    (void)[WXSyncService.sharedService pendingCount];
    NSString *seenOnlyPreClear = [seenOnlyStore backupFiles].firstObject;
    BOOL blockedStaleSeenOnlyAfterClear = ![seenOnlyStore restoreFromBackup:seenOnlyV2];
    BOOL restoredExactSeenOnlyPreClear = clearedSeenOnly && seenOnlyPreClear.length &&
        [seenOnlyStore restoreFromBackup:seenOnlyPreClear];
    [self check:clearedSeenOnly && blockedStaleSeenOnlyAfterClear && restoredExactSeenOnlyPreClear &&
        [seenOnlyStore pointsForWxid:editableCustomer] == 65 &&
        [seenOnlyStore hasSeenCloudRecordID:@"fixture-seen-only-1"]
        message:@"Seen-only clearAllData accepted an older snapshot or failed exact pre-clear recovery"];

    // 断言 2d：中断的设置导入在启动恢复事务日志时回滚 wxsettings.plist 且不破坏设置一致性
    NSString *settingsPath = [WXSettings defaultSettingsPath];
    NSData *originalSettingsData = [NSData dataWithContentsOfFile:settingsPath];
    if (originalSettingsData.length) {
        NSMutableDictionary *mutatedSettings = [[NSPropertyListSerialization propertyListWithData:originalSettingsData
            options:NSPropertyListMutableContainers format:NULL error:nil] mutableCopy];
        mutatedSettings[@"prefix"] = @"!";
        NSDictionary *undoSnapshot = @{@"files":@{settingsPath:@{@"data":originalSettingsData}}, @"prefs":@{}};
        BOOL wroteJournal = [undoSnapshot writeToFile:[seenOnlyStore fileTransactionPath] atomically:YES] &&
            [mutatedSettings writeToFile:settingsPath atomically:YES];
        SmokeCloudPointsStore *recoveredStore = [SmokeCloudPointsStore new];
        NSData *recoveredSettingsData = [NSData dataWithContentsOfFile:settingsPath];
        WXSettings *reloadedSettings = [WXSettings new];
        [self check:wroteJournal && recoveredStore != nil &&
            ![NSFileManager.defaultManager fileExistsAtPath:[recoveredStore fileTransactionPath]] &&
            [recoveredSettingsData isEqualToData:originalSettingsData] &&
            [reloadedSettings.prefix isEqualToString:WXSettings.shared.prefix]
            message:@"Interrupted settings import did not cleanly roll back during startup journal recovery"];
    }

    if (syncPkgPath.length) [NSFileManager.defaultManager removeItemAtPath:syncPkgPath.stringByDeletingLastPathComponent error:nil];
    if (pkg504Path.length) [NSFileManager.defaultManager removeItemAtPath:pkg504Path.stringByDeletingLastPathComponent error:nil];
    if (seenOnlyPkg.length) [NSFileManager.defaultManager removeItemAtPath:seenOnlyPkg.stringByDeletingLastPathComponent error:nil];
    if (savedOutboxData) [savedOutboxData writeToFile:outboxPath atomically:YES];
    else [NSFileManager.defaultManager removeItemAtPath:outboxPath error:nil];

    WXPointsStore *store = WXPointsStore.sharedStore;
    WXFreightStore *freight = WXFreightStore.shared;
    NSDate *now = NSDate.date;
    [freight apply:@"grant" cents:1000 customer:customer expiresAt:nil source:@"smoke" note:@""
        operation:@"fixture-combo-grant" batch:nil at:now];
    NSDictionary *badOrder = [store addOrderMeters:50 freightDebitCents:1001 forWxid:customer note:@"" error:nil];
    [self check:!badOrder && [store metersForWxid:customer] == 0 &&
        [[freight summaryForCustomer:customer at:now][@"balance"] integerValue] == 1000
        message:@"Failed freight debit left a partial order"];
    NSDictionary *order = [store addOrderMeters:50 freightDebitCents:400 forWxid:customer note:@"" error:nil];
    [self check:order && [store metersForWxid:customer] == 50 &&
        [[freight summaryForCustomer:customer at:now][@"balance"] integerValue] == 600
        message:@"Combined order and freight debit did not commit together"];

    // 校验会员礼遇入口（专属短链）开关与专属链接文案模板
    WXSettings *cfg = WXSettings.shared;
    BOOL prevShowLink = cfg.showMemberLinkInNotice;
    NSString *prevLinkTpl = cfg.memberLinkTemplate;
    [store setMemberShortLink:nil forWxid:customer];
    cfg.showMemberLinkInNotice = YES;
    NSString *noticeNoLink = [cfg renderNoticeForWxid:customer delta:53 meters:53 note:@"" isAdd:YES];
    [self check:![noticeNoLink containsString:@"会员商城："] && ![noticeNoLink containsString:@"(null)"]
        message:@"Notice should omit member mall link when short link cache is empty"];

    [store setMemberShortLink:@"https://zyibo.cn/abU" forWxid:customer];
    NSString *noticeWithLink = [cfg renderNoticeForWxid:customer delta:53 meters:53 note:@"" isAdd:YES];
    [self check:[noticeWithLink containsString:@"会员商城：https://zyibo.cn/abU"] &&
        ![noticeWithLink containsString:@"\n\n\n"]
        message:@"Notice did not include valid cached short link cleanly"];

    cfg.showMemberLinkInNotice = NO;
    NSString *noticeLinkOff = [cfg renderNoticeForWxid:customer delta:53 meters:53 note:@"" isAdd:YES];
    [self check:![noticeLinkOff containsString:@"会员商城：https://zyibo.cn/abU"]
        message:@"Notice still rendered member mall link when toggle was off"];

    cfg.memberLinkTemplate = kWXDefaultMemberLinkTemplate;
    NSString *defLinkMsg = [cfg renderMemberLinkMessageForLink:@"https://zyibo.cn/abU"];
    NSString *expectedDefLinkMsg = @"✦ 会员专属商城 ✦\n"
        @"尊敬的客户：\n"
        @"您的会员商城已开启：https://zyibo.cn/abU\n"
        @"输入密码，即可查询积分兑换臻选好礼。\n"
        @"温馨提示：本链接为您个人专属，请妥善保管，切勿转发或告知他人，以免积分权益受损。";
    [self check:[defLinkMsg isEqualToString:expectedDefLinkMsg]
        message:@"Default member link template did not render exact verbatim text"];

    // 校验短链校验拒绝非当前受信任域名，并校验退货通知不附带短链
    [self check:![WXPointsStore isValidMemberShortLink:@"https://evil.example/abU"] &&
        ![WXPointsStore isValidMemberShortLink:@"https://zyibo.cn/abU?x=1"]
        message:@"isValidMemberShortLink accepted untrusted host or query string"];
    cfg.showMemberLinkInNotice = YES;
    [store setMemberShortLink:@"https://zyibo.cn/abU" forWxid:customer];
    NSString *subNoticeWithLink = [cfg renderNoticeForWxid:customer delta:-10 meters:-10 note:@"" isAdd:NO];
    [self check:![subNoticeWithLink containsString:@"会员商城："]
        message:@"Sub/return notice should not include member short link"];

    cfg.memberLinkTemplate = @"自定义文案不带占位符";
    NSString *fallbackLinkMsg = [cfg renderMemberLinkMessageForLink:@"https://zyibo.cn/abU"];
    [self check:[fallbackLinkMsg isEqualToString:@"自定义文案不带占位符\nhttps://zyibo.cn/abU"]
        message:@"Member link template missing placeholder did not append fallback link"];

    [store syncMemberShortLinks:@{ customer: @"https://zyibo.cn/k8x" } complete:NO revokedWxids:nil];
    [self check:[[store memberShortLinkForWxid:customer] isEqualToString:@"https://zyibo.cn/k8x"]
        message:@"syncMemberShortLinks partial update did not update active short link"];
    [store syncMemberShortLinks:@{} complete:NO revokedWxids:@[customer]];
    [self check:[store memberShortLinkForWxid:customer] == nil
        message:@"syncMemberShortLinks partial revoke did not clear revoked short link"];

    cfg.showMemberLinkInNotice = prevShowLink;
    cfg.memberLinkTemplate = prevLinkTpl;
    [cfg save];
}
@end

@implementation MemberCenterSmokeSceneDelegate

- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)connectionOptions {
    if (![scene isKindOfClass:[UIWindowScene class]]) return;
    MemberCenterSmoke *smoke = (MemberCenterSmoke *)UIApplication.sharedApplication.delegate;
    [smoke attachToWindowScene:(UIWindowScene *)scene];
    self.window = smoke.window;
}

- (void)sceneDidBecomeActive:(UIScene *)scene {
    if (![scene isKindOfClass:[UIWindowScene class]]) return;
    MemberCenterSmoke *smoke = (MemberCenterSmoke *)UIApplication.sharedApplication.delegate;
    if (!smoke.window) {
        [smoke attachToWindowScene:(UIWindowScene *)scene];
        self.window = smoke.window;
    }
    [smoke startSmokeIfNeeded];
}

@end

int main(int argc, char *argv[]) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass([MemberCenterSmoke class]));
    }
}
