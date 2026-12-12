//
//  WXRepurchaseEngine.h
//  WeChatRepurchase
//  纯计算：采购日 → 可信周期 → 状态分层 → 今日待跟进
//  v1.1.0：一次计算产出快照（全部客户 / 今日名单 / 看板），界面共用，避免重复算。
//

#import <Foundation/Foundation.h>
#import "WXRepurchaseCommon.h"

/// 一次计算的结果，界面层全部从它取数
@interface WXRepSnapshot : NSObject
@property (nonatomic, strong) NSArray<WXRepCustomer *> *all;
@property (nonatomic, strong) NSArray<WXRepCustomer *> *today;
@property (nonatomic, strong) NSDictionary *board;
@end

typedef NS_ENUM(NSInteger, WXRepReviewScope) {
    WXRepReviewScopeThisMonth = 0,
    WXRepReviewScopeLastMonth = 1,
    WXRepReviewScopeAllTime   = 2
};

@interface WXRepurchaseEngine : NSObject

/// 主数据版本、自有数据版本和日期均未变化时复用分析快照
+ (WXRepSnapshot *)snapshot;
+ (void)invalidate;

+ (NSArray<WXRepCustomer *> *)allCustomers;
+ (WXRepCustomer *)customerForWxid:(NSString *)wxid;
+ (NSArray<WXRepCustomer *> *)todayList;
+ (NSDictionary *)dashboardNumbers;

/// 界面显示名：会员账本备注 > 旧复购备注 > 微信通讯录真实名 > wxid 后 8 位
+ (NSString *)displayNameForWxid:(NSString *)wxid bucket:(NSDictionary *)b;

/// 作战卡里的「建议打法」文字
+ (NSString *)reasonForCustomer:(WXRepCustomer *)c;

/// v1.4.0 派生「话术情形」8 类：只供话术匹配，不改 state / 今日名单 / 记账。
/// 由现成字段 daysSince / purchaseCount / cycleTrusted / graceDays 派生。
+ (WXRepScene)sceneForCustomer:(WXRepCustomer *)c;

/// 算法自检报告：逐客户列出采购日、有效间隔、周期与判定式
+ (NSString *)auditReport;

/// 挽回战果统计：本月 / 上月 / 累计跟进客户数、跟进后 7 天内复购单数、成交米数、均单与唤醒沉睡老客数
+ (NSDictionary *)recoveryStats;
+ (NSDictionary *)recoveryStatsForMonthOnly:(BOOL)monthOnly;
+ (NSDictionary *)recoveryStatsForScope:(WXRepReviewScope)scope;

@end
