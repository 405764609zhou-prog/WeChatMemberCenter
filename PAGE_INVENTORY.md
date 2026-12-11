# PAGE_INVENTORY.md — 微信会员管理插件全量页面与交互入口清点

> **基线仓库**：`F:/WeChatMemberCenter/member-ui-upgrade`（分支 `ui/member-design-upgrade`，起点 `5426452`，插件版本声明 `0.21.4`）  
> **视觉基准**：`F:/WeChatMemberCenter/previews/member-ui-confirmed/` 下 `01`～`07` 七张确认图  
> **范围原则**：严格保留源码现有业务规则、入口权限、路由打开/关闭/返回链路及小智排除边界；不按示意图凭空新增业务功能、假数据或品牌名。

---

## 一、宿主与全局入口（Entrypoints）

| 入口 ID | 触发方式 / 位置 | 源码位置 | 目标页面 / 行为 | 上下文规则 |
| --- | --- | --- | --- | --- |
| `E-01` | 微信「我」Tab 插入行「会员管理」 | `Tweak.m` (`kWXMeViewControllers`) / `WXSettingsVC.m` | 鉴权后全屏弹出 `WXMemberWorkbenchVC` | 非悬浮球主入口；独立模态首页，仅显示「关闭」按钮 |
| `E-02` | 微信 WCPluginsMgr 扩展插件入口 | `WXPluginRegister.m:1-191` (`WXPluginEntryVC`) | 展示插件卡片入口并点击进入 `WXMemberWorkbenchVC` / 设置 | 独立入口页，需遵循 `#F5F3EE`/`#141716` 设计规范 |
| `E-03` | 聊天输入快捷指令 `#设置` / `#复购` / `#导出` / `#会员` / `#查询` | `Tweak.m:580-615`, `720-905` | `#设置`→鉴权弹窗进 `WXMemberWorkbenchVC`；`#复购`→鉴权进工作台并打开跟进；`#会员`→专链弹窗；`#查询`→查询结果弹窗 | 隐藏文本命令入口，保留原鉴权与串口逻辑 |
| `E-04` | 悬浮球（微信主界面等**非单聊**环境） | `WXRepurchaseBall.m:1-927` (`WXRepBallController`), `WXRepurchaseVC.m:4920-4960` | 悬浮球展开/侧边贴合；单击→今日待跟进浮层 (`WXRepTodayPanel`)；双击→会员工作台；长按→主界面快捷悬浮菜单；左右甩动→贴边缩起 | **严禁与单聊菜单合并**！视觉按 `07-wechat-home-floating-menu.png` 升级为 Liquid Glass 球体与原生弹出菜单 |
| `E-05` | 悬浮球（微信**客户单聊**环境） | `Tweak.m:1429-1533` (`setBallTapHandler`) | 检测 `accountForChatController:` 为有效私聊客户后：单击弹出单聊专属菜单（`快捷记一笔` / `查看客户详情与流水` / `打开今日待跟进` / `取消`）；`快捷记一笔` 弹出单聊快捷记账输入框 | **必须独立保留**：上下文判断、菜单顺序、文案、双击/长按、回填行为完全保持源码逻辑，只升级视觉材质为 Liquid Glass / 统一设计弹窗 |
| `E-06` | 微信密码锁校验弹窗 | `WXAppLock.m:250-495` | 输入密码验证 / 提示 / 忘记密码→密保问题或备用码重置 | 全局敏感操作门禁弹窗 |
| `E-07` | 下单地址粘贴横幅 (`WXAddressPasteBanner`) | `Tweak.m:304-411` | 检测到下单后无收货地址（或开启常显）在窗口顶部弹出浮层横幅 | 升级为 Liquid Glass 胶囊浮层横幅与 `#527565`/`#A5C3B1` 主题 |
| `E-08` | 微信聊天内各业务弹窗（重复确认 / 运费确认 / 推荐确认 / 查询结果 / 认领码 / 专链） | `Tweak.m:293,473,546,671,900`; `WXUIHelper.m:14-125` | 系统弹窗或统一质感弹窗呈现提示、复制按钮与二次确认 | 统一 `#527565`/`#A5C3B1` tint、高对比排版与单行复制按钮 |

---

## 二、全量页面清点表（L1 / L2 / L3 / L4 / 弹窗）

> 状态适用性说明：插件本地核心数据基于本机 SQLite / plist / `NSUserDefaults` 同步读取或极快异步读取，凡无网络异步请求的本地页，「加载中」「错误」按代码实际情况标注“不适用（纯本地即时加载）”或真实异步状态（如云端同步、月榜请求、AI 测活/生成）。

| 页面 ID | 层级 | 类名 / 视图名 | 源码位置 | 对应参考图 | 实际业务差异与映射说明 | 覆盖状态 |
| --- | --- | --- | --- | --- | --- | --- |
| **P-01** | L1 首页 | `WXMemberWorkbenchVC` | `WXMemberWorkbenchVC.m:410-1074` | `01-workbench.png` | **1)** 修图笔误「累计采数」→保留源码「累计采购」。**2)** 图中有双卡「累计概览」(会员人数/累计采购/当前总积分) +「本月新增」(本月活跃/本月净采购/本月积分净增)，源码原用分段切换单卡；升级为**双 Bento 卡片同屏展示**（等权 6 项，**不高亮单项**），同时保留 `periodSwitch` 同步或直接并列展示并保留原全部入口（常用业务：`客户账本`、`今日跟进`、`商城榜单`、`云端同步`、`会员等级`、`运费补贴`、`通知设置`、`常用设置`；管理与配置：`网页管理后台`、`待补发认领码`）。**3)** 独立弹窗首页左上仅保留「关闭」。 | 正常 / 空数据(0人) / 同步中与待传状态 / 未配密钥提示 / 超大数字(`100`~`100,000,000`) |
| **P-02** | L2 列表 | `WXSettingsVC` (`customersOnly=YES`) + `WXCustomerRowCell` | `WXSettingsVC.m:997-1055`, `1897-2040`, `2814-2859` | `02-customer-list.png` | 顶部客户概览 Bento/Summary 卡片 + 搜索栏 + 客户列表卡片。保留「按等级」导航栏按钮及每行右侧「管理」快捷按钮；每张客户卡展示等级色标/徽章、客户名、等级胶囊、标签、`累计采购`、`可用积分`、`运费补贴余额`（三项等权单行不折断）。 | 正常 / 空列表 / 搜索无匹配 / 长客户名+长标签 / `100`~`100,000,000` |
| **P-03** | L3 详情 | `WXMemberCustomerVC` | `WXMemberCustomerVC.m:523-1499` | `03-customer-detail-and-actions.png` | 顶部：返回 + 导航菜单（含「编辑/管理客户」或操作入口保留）。头部客户身份卡（头像首字徽章、客户名、等级胶囊、地区、云端月榜状态胶囊）+ **3 等权 Bento 核心指标卡**（`当前积分`、`累计采购`、`运费余额` 与本月数据/升级进度条）+ 常用操作网格（`写跟进`、`发专链`、`复制账单`、`补认领码`）+ 分组列表（`收货与偏好`、`会员账本与流水`（含折叠展开）、`跟进历史`、`运费补贴账户`）。需保持 Smoke 标识符 `customer-cloud-month-rank`、`customer-header-freight-balance`、`customer-header-freight-expiry`、`customer-toggle-ledger`。 | 正常 / 无流水空状态 / 月榜查询中·离线降级 / 展开流水 / 超大数字 |
| **P-03A** | L3 弹窗 | 客户详情快捷操作菜单 / 客户管理菜单 (`editCustomerForWxid:`, 账本撤销确认等) | `WXMemberCustomerVC.m:1269-1495`; `WXSettingsVC.m:3453-3555` | `03-customer-detail-and-actions.png` (操作弹窗 & 确认弹窗) | 保留系统或统一 Liquid Glass 操作弹窗、输入框确认弹窗、二次确认弹窗（修改备注/标签、授权查询权限、撤销单笔流水、合并客户、删除客户）。 | 正常 / 输入校验失败 / Destructive 警示 |
| **P-04A** | L3/L4 表单 | `WXShippingImportVC` (填写/编辑收货人) | `WXMemberCustomerVC.m:62-294` | `04-customer-editor.png` | 保留剪贴板智能粘贴识别框、4 项表单（姓名/手机号/地区/详细地址）、底部主按钮。按 `04` 规范统一 24pt 圆角卡片、输入框圆角轮廓、必填提示与键盘避让。 | 正常 / 粘贴为空 / 识别失败 / 长地址 |
| **P-04B** | L3/L4 表单 | `WXFreightFormVC` & `WXFreightExpiryVC` | `WXFreightFormVC.m:1-133` | `04-customer-editor.png` | 保留 `freight-form-amount`、`freight-batch-estimate`、`freight-form-submit` 标识；升级顶部摘要卡、表单输入胶囊、底部主键与日期选择器卡片。 | 正常 / 无效金额报错 / 批量人数预估 |
| **P-04C** | L3/L4 表单 | `WXMemberLevelEditor` (编辑/新增等级) | `WXSettingsVC.m:830-954` | `04-customer-editor.png` | 保留名称/门槛/当前福利/升级文案/删除等级与影响预览确认；升级英雄卡与圆角表单输入风格。 | 正常 / 重复门槛或缺少 0 米校验提示 |
| **P-04D** | L3/L4 表单 | `WXTextEditorVC` (通用文案/模板/占位符编辑器) | `WXSettingsVC.m:98-256` | `04-customer-editor.png` | 保留预览切换分段开关、模板与占位符快捷标签、文本框字数统计与键盘避让。 | 正常 / 空内容保存拦截 |
| **P-04E** | L3/L4 表单 | `WXPasswordFormVC` (设置/修改管理密码) | `WXSettingsVC.m:1124-1287` | `04-customer-editor.png` | 保留密码、提示语、密保问题/答案与 16 位备用恢复码生成弹窗。 | 正常 / 旧密码校验 / 格式错误 |
| **P-05** | L2 统计 | `WXWeeklyShopExportVC` (商城榜单) | `WXMemberWorkbenchVC.m:181-402` | `05-statistics-and-ranking.png` | 顶部：周期 Bento 3 格等权概览卡（上榜人数 / 周期净采购 / 榜首米数，随周榜·月榜·年榜刷新）+ 胶囊分段切换（`周榜 / 月榜 / 年榜` + `本周 / 上周 / 其他`）+ 日期选择行 + 排行卡片（金/银/铜前三徽章、脱敏名、右对齐等宽单行米数）+ 底部「导出 CSV」主键与字段说明。 | 正常 / 加载中(`正在统计…`) / 空榜单 / 导出失败弹窗 / `100`~`100,000,000` |
| **P-06A** | L2 设置中心 | `WXSettingsHubVC` (会员设置枢纽) | `WXSettingsHubVC.m:1-191`; `WXSettingsVC.m:1602-1749` | `06-settings.png` | 顶部：**插件健康与同步信息英雄卡**（含插件标识、真实版本 `v0.21.4`、同步密钥状态、3 项同步/密码状态摘要与规则说明），下接清晰分组 InsetGrouped 卡片列表（日常经营配置 / 同步、安全与系统诊断）。保留所有二级入口与 `customHeaderView`。 | 正常 / 未配置密钥 / 待上传积压 |
| **P-06B** | L2/L3 全量设置 | `WXSettingsVC` (非 customersOnly 模式 & 子编辑器) | `WXSettingsVC.m:1851-4433` | `06-settings.png` | 含完整展开/收起手风琴区块（数据概览/入口安全/指令/通知/自定义展示/等级/开关/数据管理/日志）、独立子设置页（`记账指令`、`客户通知`、`客户称呼方式`、`占位符文案`、`自定义展示`、`会员等级`、`行为开关`、`数据与安全`、`运行诊断`、`开发者工具`、`操作日志`）。保留 `WXUIStylePage` + 统一开关 `#527565`/`#A5C3B1` + 24pt 卡片头。 | 正常 / 折叠收起 / 日志分页加载 / 重置清空确认 |
| **P-06C** | L3 子页 | `WXBlocksOrderVC` / `WXSectionOrderVC` / `WXTemplateLibraryVC` / `WXProtectionScopeVC` / `WXCommandGuideVC` | `WXSettingsVC.m:257-674, 1058-1123, 1530-1568` | `06-settings.png` | 保留排序拖拽、开关、通知预设库、密码保护范围勾选、指令速查与试算；统一页面背景、字体、圆角与图标徽章。 | 正常 / 空模板 / 拖放编辑 |
| **P-06D** | L3 客户明细 | `WXLevelCustomersVC` / `WXReferralHistoryVC` / `WXCustomerRecordsVC` / `WXCustomerFreightVC` / `WXFreightSettingsVC` / `WXFreightBatchNoticesVC` | `WXMemberCustomerVC.m:296-521`; `WXSettingsVC.m:675-828, 1315-1528` | `02`/`03`/`05`/`06` | 统一卡片圆角、等权 Bento 概览头（`WXCustomerFreightVC`、`WXFreightSettingsVC` 顶部 3 格等宽统计卡、`WXCustomerRecordsVC` 顶部汇总卡）、单行数字与单位不折断、`freight-grant-all` 等 Smoke 标识保留。 | 正常 / 暂无流水·记录 / 筛选切换 / 测试模式提示 |
| **P-07** | L1/L2 复购系统 | `WXRepurchaseMainVC` / `WXRepTodayPanel` / `WXRepDetailPanel` | `WXRepurchaseVC.m:560-716, 816-1721, 4432-4862` | `01`/`02`/`03`/`05` | **今日浮层**：Liquid Glass 柔和底部弹出容器（带顶部拖拽条、圆形关闭按钮、待跟进人数、`查看全部客户`与列表）。**复购队列主页**：5 段胶囊切换（今日/冲级/大客/全部/记录）、筛选按钮、客户卡（含跟进状态与行动点）。**复购作战卡**：顶部自适应 4 项 Bento 数字格（累计采购/积分/距上次/周期）、临门冲级与够换礼高亮条、AI 提示词/本地话术卡片、换一句/更多菜单、`记录跟进结果` 主键。保留 `WXRepTheme` `selfcheck.py` 全部硬约束（见设计规范）。 | 正常 / 今日 0 人诊断原因空状态 / AI 生成中 / AI 报错降级本地 / 超长话术与人名 |
| **P-08** | L3/L4 复购子页 | `WXRepDraftEditorVC` / `WXRepTemplateEditVC` / `WXRepTextEditorVC` / `WXRepLibraryVC` / `WXRepModelVC` / `WXRepModelFormVC` / `WXRepAIHelpVC` / `WXRepAuditVC` / `WXRepRoleEditorVC` / `WXRepPersonaListVC` / `WXRepWebAIVC` / `WXRepMutedListVC` / `WXRepurchaseSettingsVC` / `WXRepReviewCardView` | `WXRepurchaseVC.m:720-815, 1725-4424` | `04` / `06` | 覆盖全部复购深度编辑页、模型配置与测活、说话人设、话术库分类展开、AI 网页助手、免打扰名单、算法自检、周期复盘卡片（`WXRepReviewCardView` 本月/累计切换）及全部设置页。统一 `#F5F3EE`/`#141716` 底色、`#FFFFFF`/`#222724` 卡片、`#527565`/`#A5C3B1` 主色、`24pt` 卡片圆角、等宽数字、键盘避让与 44×44pt 触控区域。 | 正常 / 空模型·空免打扰·空历史 / AI 连通测试中 / 错误提示 / 长文本 |
| **P-09** | 悬浮交互层 | `WXRepBallView` + 主界面 Liquid Glass 菜单弹窗 + 单聊 ActionSheet & 快捷记账弹窗 | `WXRepurchaseBall.m:1-927`; `Tweak.m:1429-1533` | `07-wechat-home-floating-menu.png` | **1)** 悬浮球本体：Liquid Glass 圆形质感容器 + 内高光环 + 品牌图标 + 极克制待跟进数字角标（保留 `highlighted` 二元逻辑与 3s 贴边缩边 `collapsed` 窄胶囊状态，满足 `selfcheck.py` 全部物理手势与状态校验）。**2)** 主界面悬浮菜单 vs 单聊菜单严格分离，原触发、菜单顺序、功能均不合并。 | 展开态(有/无提醒数字) / 贴边缩起态 / 长按·单击菜单弹出态 / 浅深色自适应 |
| **P-10** | 其它入口与插件页 | `WXPluginEntryVC` / `SFSafariViewController` 网页后台 | `WXPluginRegister.m:60-191`; `WXSyncService.m:196-215` | `01` / `06` | `WXPluginEntryVC` 对齐 `#F5F3EE`/`#141716` 与 `24pt` 暖极简卡片；网页后台使用 `SFSafariViewController` 原生 `preferredControlTintColor = WXUIAccent()`。 | 正常 / 已同步 / 无效 URL 防护 |
