//
//  WXPluginBridge.h
//  WeChatPoints
//
//  v0.14.0：插件扩展对接层。
//  给以后要并存的「复购插件」「运营插件」等独立 dylib 用，主插件只提供只读数据
//  和入口注册，不反向依赖任何扩展插件，也不参与记账链路。
//
//  两种对接方式：
//   A. 同进程（两个 dylib 都注入微信）：直接 NSClassFromString(@"WXPluginBridge")
//      调 registerExtensionWithId / addEntryWithId / sharedSnapshot。
//   B. 文件式：扩展插件往 extensionsDirectory 下写一个 <id>.plist
//      （id / title / version / entryTitle / entryDetail），主插件后台会自动扫描显示。
//
//  所有数据都是本地沙盒文件，不联网、不上传。
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

/// 每处理一条插件指令后发一次（记账/查询/备注都会发）。
/// userInfo: @{ @"content": 指令原文, @"wxid": 客户 wxid, @"time": 时间字符串 }
extern NSString * const WeChatPointsDidHandleCommandNotification;

/// v0.14.2：主数据文件 wxpoints_data.plist 落盘完成后广播（约 300ms 合并写盘）。
/// 只读文件型插件（复购插件）监听这个即可实时 reload 重算分析。
/// 主线程派发；userInfo: @{ @"path": 数据文件路径, @"time": 时间戳,
///                         @"customerCount": 客户数, @"schema": @"wxpoints.datafile.v1" }
/// 关键保证：收到通知时文件已经是最新内容，不会读到旧数据。
extern NSString * const WeChatPointsDataFileDidUpdateNotification;

@interface WXPluginBridge : NSObject

+ (instancetype)shared;

#pragma mark - 数据目录 / 快照

/// 主数据目录（微信沙盒 Library/WeChatPoints）
+ (NSString *)sharedDataDirectory;
/// 扩展插件清单目录（放 <id>.plist）
+ (NSString *)extensionsDirectory;
/// 固定名字的共享快照文件
+ (NSString *)snapshotPath;

/// 只读数据快照：schema / pluginVersion / generatedAt / totalCustomers /
/// statistics / levels / customers[]（含积分、米数、等级、排名、标签、最近流水）。
/// 扩展插件可直接拿，不必自己解析 plist。
+ (NSDictionary *)sharedSnapshot;
/// 给同进程经营助手的只读摘要。只有日期、数量与任务进度，不含客户标识和流水原文。
+ (NSDictionary *)operatingContext;
/// 把快照写成 JSON 文件并返回路径（后台「导出对接快照」用）
+ (NSString *)exportSnapshotJSON;

#pragma mark - 扩展插件注册（同进程）

/// 扩展插件启动时登记自己，例如：
///   [B registerExtensionWithId:@"repurchase" title:@"复购插件" version:@"1.0.0"];
+ (void)registerExtensionWithId:(NSString *)identifier
                           title:(NSString *)title
                         version:(NSString *)version;

/// 在主插件后台「数据管理」里挂一个可点击入口；handler 里自行 present 自己的界面。
+ (void)addEntryWithId:(NSString *)identifier
                  title:(NSString *)title
                 detail:(NSString *)detail
                handler:(void (^)(void))handler;

/// 已登记（运行时 + 文件式）的扩展插件
+ (NSArray<NSDictionary *> *)registeredExtensions;
/// 后台要显示的可点击入口（含文件式登记项）
+ (NSArray<NSDictionary *> *)extensionEntries;
/// 给后台 cell 用的一行摘要
+ (NSString *)extensionSummary;
/// 本次启动已广播多少次数据更新（供后台确认监听链路真的在跑）
+ (NSString *)bridgeStatus;
/// 点击第 index 个入口（from 供扩展插件 present 页面）
+ (void)runEntryAtIndex:(NSUInteger)index from:(UIViewController *)vc;

#pragma mark - 事件

/// 由 hook 层在一条指令被处理后调用（不改记账内核）
+ (void)didHandleCommand:(NSString *)content targetWxid:(NSString *)wxid;
+ (void)noteDataBroadcast;

@end
