//
//  WXConfig.h
//  WeChatPoints
//
//  ★ 微信版本升级后，绝大部分情况只需要改这个文件 ★
//  改完重新 make 编译即可。
//

#ifndef WXConfig_h
#define WXConfig_h

#import <Foundation/Foundation.h>

#pragma mark - 1. 指令配置（按你的习惯改）

// 记账指令前缀。默认 "#"，避免污染正常聊天。
// 例如发送： #加100   或   #布料100米
static NSString * const kWXRecordPrefix = @"#";

// 查询指令（不含前缀，配置层会自动加前缀拼成 #查）
// 带前缀是为了避免客户发"查积分"时误触发你的管理面板。
#define kWXQueryCommands @[@"查", @"查询", @"查积分", @"积分", @"查账", @"账本", @"客户账本"]

// 复购提醒指令（后台提醒老板，不自动发客户）
static NSString * const kWXRepurchaseCommand = @"复购";

// 全量导出指令（不含前缀）
#define kWXExportCommands @[@"导出", @"全部", @"明细表"]

// 客户名备注指令： #备注 张三
static NSString * const kWXAliasCommand = @"备注";

// 打开可视化设置面板的指令： #设置
static NSString * const kWXSettingsCommand = @"设置";

#pragma mark - 2. 记账指令词（识别"增加"动作）

// 指令里包含这些词之一 + 数字，就记一笔。按顺序匹配。
#define kWXAddKeywords @[@"加", @"增加", @"积分+", @"布料", @"米", @"记", @"入账", @"充值"]

// 减少积分（退货等）
#define kWXSubKeywords @[@"减", @"减少", @"扣除", @"积分-", @"退货", @"退款"]

#pragma mark - 3. 微信 hook 点（版本相关，见 README 的"适配新版本"章节）

// 消息管理器类名。CMessageMgr 从微信 6.x 一直用到 8.0.x，较稳。
static NSString * const kWXMessageMgrClass = @"CMessageMgr";

// 消息封装类名（用于读取 content / from / to）

// 收到/发出消息时触发的方法（方法名随版本变化，这是最可能要改的地方）
// 8.0.x 常见候选：
//   AsyncOnAddMsg:MsgWrap:      <- 首选，两个参数
//   AddMsg:MsgWrap:             <- 老版本
//   onAddMessage:               <- 部分版本
//   addMessage:                 <- 部分版本
// 用 Frida 脚本 tools/probe.js 抓当前版本实际调用的方法。
static NSString * const kWXMessageHookSelector = @"AsyncOnAddMsg:MsgWrap:";

// CMessageWrap 里取字段的 key（不同版本字段名可能变）
static NSString * const kWXFieldContent = @"m_nsContent";
static NSString * const kWXFieldFrom    = @"m_nsFromUsr";
static NSString * const kWXFieldTo      = @"m_nsToUsr";
static NSString * const kWXFieldLocalID = @"m_nsMsgLocalID";

// 自己的 wxid（用于区分"我发出的消息"和"客户发来的消息"）
// 留空 = 自动从微信里读；读不到就手动填，形如 wxid_abc123def
// v0.13.2：本机自动识别失败（弹"客户积分"显示老板自己的分、客户查询无回复），
// 按微信数据目录名强制填写。换微信账号时必须改这里。
// 留空即可，运行时会自动识别当前登录微信号；仅当自动识别失效时再手动填写。
static NSString * const kWXMyWxid = @"";

#pragma mark - 4. 行为开关

// 识别到指令后，是否阻止这条消息真的发给客户（YES = 客户看不到你的指令）
static BOOL const kWXSwallowCommandMessage = YES;

// 记账成功后是否弹窗确认（NO = 只在状态栏显示短暂提示）
static BOOL const kWXShowConfirmAlert = YES;

// 是否把每一笔记账同时写一份明文 CSV（方便你导出到电脑）
static BOOL const kWXWriteCSV = YES;

#pragma mark - 5. 存储

// 数据存到微信沙盒 Documents 下的文件名
static NSString * const kWXDataPlistName = @"wxpoints_data.plist";
static NSString * const kWXDataCSVName   = @"wxpoints_records.csv";

// 配置文件名（指令词、等级表、开关都存在这里，可在面板里改）
static NSString * const kWXSettingsPlistName = @"wxsettings.plist";

// 应用组 App Group（留空 = 只存微信沙盒，外部取不到）
// 如果填了 App Group ID，数据会写到共享目录，配套的记录查看 App 能读到。
static NSString * const kWXAppGroupID = @"";

#pragma mark - 6. 会员等级（默认，可在面板里改）

// 每个等级：min = 达到该等级所需累计米数，name = 等级名，benefit = 当前等级福利
// upgradeBenefit = 升到该等级后可享文案（客户通知里“升级后享”使用）
// 按 min 从小到大排。累计米数落在哪档就显示哪档。1 米 = 1 积分。
#define kWXDefaultLevels @[\
    @{ @"min":@0,     @"name":@"普通会员", @"benefit":@"暂无专属福利", @"upgradeBenefit":@"暂无" },\
    @{ @"min":@500,   @"name":@"银牌会员", @"benefit":@"全店95折", @"upgradeBenefit":@"1️⃣ 全店95折\n2️⃣ 专属客服对接" },\
    @{ @"min":@2000,  @"name":@"金牌会员", @"benefit":@"全店9折 + 运费补贴", @"upgradeBenefit":@"1️⃣ 全场布料9折\n2️⃣ 优先排单发货\n3️⃣ 专属客服对接" },\
    @{ @"min":@5000,  @"name":@"钻石会员", @"benefit":@"全店85折 + 免费打样", @"upgradeBenefit":@"1️⃣ 全场布料85折\n2️⃣ 免费打样\n3️⃣ 优先排单发货" },\
    @{ @"min":@10000, @"name":@"至尊VIP",  @"benefit":@"全店8折 + 专属客服 + 优先发货", @"upgradeBenefit":@"1️⃣ 全场布料8折\n2️⃣ 专属客服\n3️⃣ 优先发货" }\
]

#pragma mark - 7. 客户通知（记账后自动填进输入框，你确认后发送）

// 是否默认显示悬浮球入口（v0.5 起默认关闭，主入口改为微信「我」页面）
static BOOL const kWXFloatingBallEnabled = NO;

// 是否默认开启"客户通知"（记账后把下面模板渲染后填进输入框）
static BOOL const kWXAutoFillNotice = YES;

// 是否默认清空指令输入（防止 #加100 误发给客户）
static BOOL const kWXClearCommandInput = YES;

// 客户通知占位符（区分大小写）：
//   {客户名}       -> 按设置使用客户微信昵称、备注名或性别称呼
//   {本次米数}     -> 本次登记米数
//   {本次积分}     -> 本次积分（1米=1积分）
//   {当前积分}     -> 当前积分
//   {累计米数}     -> 累计米数
//   {等级}         -> 当前等级
//   {等级福利}     -> 当前等级福利
//   {排名行}       -> 后台开启排名时显示“当前排名：第 X 名”，关闭则整行为空
//   {排名}         -> 纯数字排名（兼容旧模板）
//   {升级提醒}     -> “再采购 X 米，即可升级为XXX”
//   {升级福利}     -> 下一等级升级后享文案
//   {自定义内容}   -> 后台自定义展示区（标题/内容/链接），按后台排序输出
//   {备注}         -> 本次备注
// 注意：这是发给客户看的，排名默认关闭。
static NSString * const kWXDefaultNoticeTemplate = @"[庆祝][庆祝]{客户名}，感谢您的信任，本次采购已登记完成！\n"
    @"本次登记：{本次米数} 米\n"
    @"本次奖励：{本次积分} 积分（已到账）\n"
    @"累计米数：{累计米数} 米\n"
    @"当前积分：{当前积分}\n"
    @"会员等级：{等级}\n"
    @"会员福利：{等级福利}\n"
    @"{排名行}\n"
    @"{升级提醒}\n"
    @"{升级福利}\n"
    @"{自定义内容}\n"
    @"有任何问题随时微信滴滴我，一直都在~";

// 减少积分/退货时的客户通知模板，避免显示“奖励”
static NSString * const kWXDefaultSubNoticeTemplate = @"{客户名}，本次积分调整已完成。\n"
    @"本次调整：{本次米数} 米 / {本次积分} 积分\n"
    @"累计米数：{累计米数} 米\n"
    @"当前积分：{当前积分}\n"
    @"会员等级：{等级}\n"
    @"会员福利：{等级福利}\n"
    @"{排名行}\n"
    @"{自定义内容}\n"
    @"有任何问题随时微信滴滴我，一直都在~";

#pragma mark - 8. 新增强开关默认值

// 称呼方式：0=自动识别性别+失败回退，1=固定回退称呼，2=仅显示名不加后缀
static NSString * const kWXDefaultSalutationFallback = @"老板";
static NSString * const kWXDefaultNoticeRankTitle = @"积分排名";

// 客户通知里默认不显示排名
static BOOL const kWXDefaultShowRankInNotice = NO;

// 默认显示升级提醒、默认开启重复确认、默认关闭测试模式
static BOOL const kWXDefaultShowUpgradeReminder = YES;
static BOOL const kWXDefaultDuplicateConfirm = YES;
static NSInteger const kWXDefaultDuplicateWindowSeconds = 10;
static BOOL const kWXDefaultTestMode = NO;

// 复购提醒：默认开启，30 天未采购列入提醒
static BOOL const kWXDefaultRepurchaseEnabled = YES;
static NSInteger const kWXDefaultRepurchaseDays = 30;

// 常用备注标签
#define kWXDefaultQuickNotes @[@"正常采购", @"补录", @"退货扣减", @"活动赠送", @"数据修正", @"老客户优惠"]

// 自定义展示区：title=标题，content=内容或链接，enabled=是否启用
#define kWXDefaultCustomBlocks @[]

#pragma mark - 通知文案分块（可拖动排序 / 每块可开关）
// 开启后用"分块模式"渲染客户通知：按 noticeBlocks 顺序拼接每块文案，再做占位符替换。
// 每块结构：key(唯一标识) / text(文案模板，含占位符) / enabled(是否显示)。
// 关闭则用旧的整段 noticeTemplate 自由文本。
static BOOL const kWXDefaultNoticeUseBlocks = YES;

// 默认文案块（加分的；减分场景由 isAdd 决定用 noticeBlocks 还是 subNoticeBlocks）
#define kWXDefaultNoticeBlocks @[\
    @{ @"key":@"head",    @"enabled":@YES, @"text":@"[庆祝][庆祝]{客户名}，感谢您的信任，本次采购已登记完成！" },\
    @{ @"key":@"meters",  @"enabled":@YES, @"text":@"本次登记：{本次米数} 米" },\
    @{ @"key":@"points",  @"enabled":@YES, @"text":@"本次奖励：{本次积分} 积分（已到账）" },\
    @{ @"key":@"total",   @"enabled":@YES, @"text":@"累计米数：{累计米数} 米" },\
    @{ @"key":@"curpts",  @"enabled":@YES, @"text":@"当前积分：{当前积分}" },\
    @{ @"key":@"level",   @"enabled":@YES, @"text":@"会员等级：{等级}" },\
    @{ @"key":@"benefit", @"enabled":@YES, @"text":@"会员福利：{等级福利}" },\
    @{ @"key":@"rank",    @"enabled":@NO,  @"text":@"{排名行}" },\
    @{ @"key":@"upgrade", @"enabled":@YES, @"text":@"{升级提醒}\n{升级福利}" },\
    @{ @"key":@"custom",  @"enabled":@YES, @"text":@"{自定义内容}" },\
    @{ @"key":@"foot",    @"enabled":@YES, @"text":@"有任何问题随时微信滴滴我，一直都在~" }\
]

// 减分/调整场景的默认文案块
#define kWXDefaultSubNoticeBlocks @[\
    @{ @"key":@"head",    @"enabled":@YES, @"text":@"{客户名}，本次积分调整已完成。" },\
    @{ @"key":@"adjust",  @"enabled":@YES, @"text":@"本次调整：{本次米数} 米 / {本次积分} 积分" },\
    @{ @"key":@"total",   @"enabled":@YES, @"text":@"累计米数：{累计米数} 米" },\
    @{ @"key":@"curpts",  @"enabled":@YES, @"text":@"当前积分：{当前积分}" },\
    @{ @"key":@"level",   @"enabled":@YES, @"text":@"会员等级：{等级}" },\
    @{ @"key":@"benefit", @"enabled":@YES, @"text":@"会员福利：{等级福利}" },\
    @{ @"key":@"rank",    @"enabled":@NO,  @"text":@"{排名行}" },\
    @{ @"key":@"custom",  @"enabled":@YES, @"text":@"{自定义内容}" },\
    @{ @"key":@"foot",    @"enabled":@YES, @"text":@"有任何问题随时微信滴滴我，一直都在~" }\
]

// 后台板块排序：默认顺序（section 标题）。用户可在后台拖动调整。
#define kWXDefaultSectionOrder @[@"数据概览", @"入口与安全", @"指令设置", @"客户通知", \
                                 @"自定义展示", @"会员等级", @"客户管理", @"行为开关", \
                                 @"数据管理", @"操作日志"]

#pragma mark - 模板库（v0.8：多套可命名模板，任选其一启用）
// 每套模板：name / addText / subText。用户在后台"模板库"里新增、编辑、删除、选用。
// {key} 用内置模板内容作为一份预置；启用哪套由 activeTemplateName 决定。
#define kWXDefaultNoticeTemplates @[\
    @{ @"name":@"默认·完整版", @"addText":kWXDefaultNoticeTemplate, @"subText":kWXDefaultSubNoticeTemplate }\
]
static NSString * const kWXDefaultActiveTemplateName = @"默认·完整版";

// 文案块之间的空行：NO=紧凑(单换行，客户看到的就是设置里的一行一行)，YES=空一行
static BOOL const kWXDefaultBlockSpacing = NO;

#pragma mark - 升级文案模板（v0.9：可自定义，不再固定）
// 客户通知里的 {升级提醒} / {升级福利} 支持自定义。可用占位符：
//   {差额米数}   -> 距离下一等级还差多少米
//   {下一等级}   -> 下一等级名称（如 银牌会员）
//   {下一等级福利} -> 下一等级的 upgradeBenefit 文案
//   {当前等级}   -> 当前等级名
//   {当前米数}   -> 当前累计米数
// 留空 = 用内置默认文案。
static NSString * const kWXDefaultUpgradeReminderTemplate = @"温馨提醒：再采购 {差额米数} 米，即可升级为{下一等级}";
static NSString * const kWXDefaultUpgradeBenefitTemplate  = @"升级后可享：\n{下一等级福利}";

#pragma mark - 9. v0.5 新增：版本号 / hook 点 / 密码保护动作

// 插件版本号（后台首页显示，方便一眼确认注入的是不是最新版）
static NSString * const kWXPluginVersion = @"0.18.13";

// 配置结构版本号：升级时若低于此值，执行一次性迁移（如替换旧通知模板、初始化文案块/板块顺序）
static NSInteger const kWXSettingsSchemaVersion = 5;

#pragma mark - 发送前拦截（方案A：在消息真正发出前识别指令并取消发送）
// 目标：客户不再收到 #加100 这类原始指令。
// 微信发文本消息的常见候选（版本相关，需按实际版本挑，可用 probe 脚本确认）：
//   类：CMessageMgr / MMMessageMgr / MessageMgr
//   方法：SendMessage: / sendMessage: / SendMessage:toUser: / sendTextMessage:...
// 这里给候选列表，运行时逐个尝试 method_setImplementation。
#define kWXSendMgrClasses @[@"CMessageMgr", @"MMMessageMgr", @"MessageMgr"]
// 发送 hook 的候选选择器在 Tweak.m 的 WXInstallSendHooks 里直接列出，
// 这里不再保留一份从未被读取的重复常量表（v0.14.0 清理）。

// 是否启用「发送前拦截」（方案A：客户收不到原始指令）。出问题可在后台关掉，退回旧行为。
static BOOL const kWXDefaultInterceptBeforeSend = YES;

// 是否启用「输入即处理」（方案C，主方案）：输入完整指令后立即记账并把输入框换成通知文案，
// 指令从不真正发出。不依赖微信发送方法名，适配最稳。出问题可在后台关掉。
static BOOL const kWXDefaultInputReactive = NO;

#pragma mark - 「我」页面入口（替代悬浮球）
// 微信「我」页面类名及表格数据源方法候选。hook 后在列表末尾插入一行「会员管理」。
// 8.0.x 常见：MMMeViewController / MeViewController / NewMainMeViewController
#define kWXMeViewControllers @[@"MMMeViewController", @"MeViewController", @"NewMainMeViewController", @"MMMeViewController2"]

#pragma mark - 密码保护动作（后台可逐项勾选哪些操作需要密码）
// 每项：key（内部标识）、name（显示名）、def（默认是否保护）
#define kWXProtectedActions @[\
    @{ @"key":@"enterPanel",    @"name":@"进入管理后台",   @"def":@YES },\
    @{ @"key":@"clearData",     @"name":@"清空数据",       @"def":@YES },\
    @{ @"key":@"restore",       @"name":@"从备份恢复",     @"def":@YES },\
    @{ @"key":@"export",        @"name":@"导出数据",       @"def":@NO  },\
    @{ @"key":@"undo",          @"name":@"撤销记账",       @"def":@YES },\
    @{ @"key":@"clearLog",      @"name":@"清除操作日志",   @"def":@YES },\
    @{ @"key":@"editSettings",  @"name":@"改指令/等级/模板", @"def":@NO  },\
    @{ @"key":@"resetSettings", @"name":@"恢复默认设置",   @"def":@YES }\
]

#pragma mark - 8. 会员商城（新客户入会弹窗用）

// 会员商城客户页地址。新客户入会弹窗里展示给老板复制发给客户；认领码页支持 ?code= 自动填入。
// 上线后若换域名只改这里。
static NSString * const kWXMemberMallURL = @"https://member-gift-center-2026.pages.dev/";

// 同步接口地址：必须直连 Worker。Pages 域名挂不上 /api/* 路由（账号下没有可用区域），
// POST 打到 Pages 静态站会返回 405。商城客户页地址仍用上面的 kWXMemberMallURL，不变。
// 日后若路由能绑上，再把这里改回 Pages 域名下的 /api/v1。
static NSString * const kWXSyncAPIBaseURL = @"https://mall-backend.405764609zhou.workers.dev/api/v1";

#endif /* WXConfig_h */






