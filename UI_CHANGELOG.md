# UI_CHANGELOG.md — 微信会员管理插件 UI/UX 全面升级交付记录

> **工作树**：`F:/WeChatMemberCenter/member-ui-upgrade`（分支 `ui/member-design-upgrade`，基线 `5426452`，当前版本号 `0.21.4`）  
> **设计基准**：`F:/WeChatMemberCenter/previews/member-ui-confirmed/` (`01`～`07`)，详情见 [`UI_DESIGN_SYSTEM.md`](./UI_DESIGN_SYSTEM.md) 与 [`PAGE_INVENTORY.md`](./PAGE_INVENTORY.md)  
> **边界声明**：未修改 `.github/workflows/`；未推送分支/标签、未触发 GitHub Actions、未触碰线上 D1；小智语音相关代码严格排除。`tools/MemberCenterSmoke.m` 已补充六档数字三宽度排版断言，`tools/run-member-center-smoke.sh` 已修复此前 `simctl list` 30s 超时问题（放宽至 90s 并先校验退出码再解析 JSON）。

---

## 一、核心设计与基础组件层改动

| 文件 | 核心符号 / 行范围 | 改动内容 | 状态 / 适配覆盖 |
| --- | --- | --- | --- |
| `WeChatPointsTweak/WXMemberUI.h`<br>`WeChatPointsTweak/WXMemberUI.m` | 全局色彩与尺度 Token、`WXUILiquidGlassView`、`WXUIGlassButton`、`WXUIBentoMetricView`、`WXUIBentoGridCard`、`WXMemberUI` | 1. 统一语义色板：浅色底 `#F5F3EE` / 深色底 `#141716`；浅色不透明卡 `#FFFFFF` / 深色 `#222724`；浅色主绿 `#527565` / 深色 `#A5C3B1`。<br>2. 统一排版与尺度：大标题 `34pt`、板块 `20pt`、正文 `15–17pt`、统计数字 `24–32pt` 等宽自适应、辅助 `13pt`；卡片圆角 `24pt` continuous、页边距 `20pt`（窄屏 `<360pt` 自适应 `16pt`）、卡片间距 `12pt`、板块间距 `28pt`、触控 `>=44×44pt`（分段胶囊统一升级至 `WXUIMinimumTarget = 44pt`）。<br>3. Liquid Glass 交互层：`WXUILiquidGlassView` 运行时基于 `operatingSystemVersion.majorVersion >= 26` + `NSClassFromString(@"UIGlassEffect")` 探测原生玻璃效果（消除旧版 Xcode SDK `@available(iOS 26.0, *)` 兼容风险），iOS 14–25 自动回退 `UIBlurEffectStyleSystemChromeMaterial` / `SystemUltraThinMaterial` 与动态高光描边；`WXUIGlassButton` 提供 `44×44pt` 触控热区圆形玻璃导航按钮。<br>4. Bento 动态防截断组件：`WXUIBentoMetricView` 将数值与单位按同基线 `NSAttributedString` 组合（等宽数字、单行 `NSLineBreakByClipping`、`minimumScaleFactor = 0.58`）；`WXUIBentoGridCard` 新增独立 `footerContainer`（`setFooterView:`，防止重排时误删底部说明/有效期标签）及 `embedded` 模式（修复嵌入卡片双倍内边距与深色切换边框泄漏），在值变更和宽度变更时实时重算 3/2/1 列布局。 | 浅/深色：已代码覆盖<br>Dynamic Type：AX 分类自动切竖排<br>窄屏 `280/335/390pt`：静态与 Smoke 断言覆盖，待 ARM 模拟器实跑 |
| `Repurchase/WXRepTheme.m` | `WXRepMetricCard`、`WXRepBoardCard`、`cardAlt`、`ink*`、`line`、`accentSoft`、`stateSoft:`、`emptyStateWithFrame:`、`pad`、`gap`、`radius`、`smallRadius` | 1. 复用 `WXUIBackground()`/`WXUISurface()`/`WXUIAccent()`/`WXUICardRadius`(`24pt`)/`WXUIPageInset`(`20pt`)，`accentSoft` 与 `stateSoft:` 均改为动态半透明色以兼容深色模式，`emptyStateWithFrame:` 改用 `WXUIAccentSurface()` / `WXUIAccent()`。<br>2. `WXRepMetricCard` 与 `WXRepBoardCard` 升级为 `monospacedDigitSystemFontOfSize` + 单行自适应缩放（`minimumScaleFactor = 0.55`、`NSLineBreakByClipping`、`kCACornerCurveContinuous`），避免大额数字在复购模块被省略截断。<br>3. 完整保留 `WXRGB(242, 106, 61)`、`WXRepMetricCard`、`WXRepBoardCard` 与 `boardCardWithValue` 满足 `selfcheck.py` 全部静态契约。 | 浅/深色：已代码覆盖<br>`selfcheck.py` 通过 |

---

## 二、逐页 UI 实现与差异/状态记录

| 页面 ID | 文件与类 | 改动摘要 | 业务一致性与已知差异说明 | 待真机/模拟器实跑项 |
| --- | --- | --- | --- | --- |
| **P-01** | `WeChatPointsTweak/WXMemberWorkbenchVC.m` (`WXMemberWorkbenchVC`) | 1. 独立模态首页采用大标题（`prefersLargeTitles = YES`）及右上角圆形 Liquid Glass「关闭」按钮；从导航栈 push 时自动保留返回手势/按钮。<br>2. 「经营概览」改为**两张并排堆叠的等权 `WXUIBentoGridCard`**（「累计概览」：`会员人数`/`累计采购`/`当前总积分`；「本月新增」：`本月活跃`/`本月净采购`/`本月积分净增`），全部 6 项指标同字重、同背景、**不高亮单项**，修正浅色稿「累计采数」笔误为「累计采购」，同步状态胶囊使用 `WXUIStatusPill` 动态配色。<br>3. 「常用业务」与「管理与配置」改为 `24pt` 圆角不透明分组列表卡（`WXWorkbenchRow`），保留全部既有业务入口（`今日跟进` 保留红点与 `accessibilityLabel = @"今日跟进"`、`客户管理`、`商城榜单`、`双向同步`、`待补发认领码`（无待补发自动隐藏及相邻分割线）、`会员等级`、`运费补贴`、`通知设置`、`会员管理后台`、`常用设置`）。<br>4. 异步账本统计增加 `ledgerGeneration` 防旧覆盖，跳转加防连点保护。 | 原源码用分段控件单卡切换累计/本月，现按 `01` 确认基准改为双 Bento 卡同时展示且等权；所有既有一二级入口和同步弹窗完整保留。 | 实机截图验收（浅/深色、滚动弹性、0 客户空状态、`100,000,000` 米自动切换 2 列高度自适应） |
| **P-05** | `WeChatPointsTweak/WXMemberWorkbenchVC.m` (`WXWeeklyShopExportVC`) | 1. 顶部新增 3 列等权 `WXUIBentoGridCard`（`上榜人数`、`周期净采购`、`榜首采购`），跟随周/月/年榜切换同步刷新，支持小数与亿级数值单行展示。<br>2. 保留 `periodSegment`、`presets`（全宽保证兼容 Smoke）及 `UIDatePicker` 日期行，升级为 `styledSegmentedControlWithItems:` 胶囊样式。<br>3. 榜单列表包装进 `24pt` 圆角不透明卡片，补充「正在统计周期榜单…」加载指示器与图标化空状态；前三名采用金/银/铜排名徽章，右对齐等宽单行 net meters 防止挤压裁切。 | 保留全部 `rankingForPeriod:date:` 与 CSV 导出密码校验路径。 | 模拟器 `auditWeeklyUI` 通过与截图核对 |
| **P-03 / P-04A** | `WeChatPointsTweak/WXMemberCustomerVC.m` (`WXMemberCustomerVC`、`WXShippingImportVC`、`WXCustomerFreightVC`、`WXCustomerRecordsVC`、`WXReferralHistoryVC`) | 1. 客户详情页右上新增 Liquid Glass `...` 快捷菜单按钮，保留原有 4 分组表头与 4 枚「常用操作」快捷卡（窄屏/AX 大字重排 2×2）。<br>2. 顶部重建为三张 `24pt` 暖极简卡片：**客户身份卡**（首字头像圆徽、客户名、等级金标、地区、云端月榜状态与升级进度条）+ **核心账户 3 列等权 Bento**（`当前积分`/`累计采购`/`运费余额` + `有效期限`，保留全部 Smoke ID）+ **本月与节奏 3 列等权 Bento**（`本机本月采购` ↔ `云端本月净拿货`、`采购单数`、`距上次采购`）。<br>3. `WXShippingImportVC` 升级 `24pt` 不透明双卡与 `44pt` 按钮触控高度；`WXCustomerFreightVC` 与 `WXCustomerRecordsVC` 顶部均升级为 `WXUIBentoGridCard` / 等宽数字大卡及胶囊分段筛选；`WXReferralHistoryVC` 统一 `WXUIStylePage`/`WXUIStyleCell` 与空状态行。 | 保留云端月榜不可用时本地回退提示（不回退总榜）与全部流水展开/撤销逻辑。 | 模拟器客户详情、`15-member-ledger-dark` 与 `11-shipping-import` 截图确认 |
| **P-04B** | `WeChatPointsTweak/WXFreightFormVC.m` (`WXFreightFormVC`、`WXFreightExpiryVC`) | 顶部作用域摘要改用 `#FFFFFF`/`#222724` `24pt` 卡片，`操作金额`/`操作备注` 改为 `[WXMemberUI formInputFieldContainerWithTitle:required:field:]`（带红色 `*` 必填提示与圆角微灰/深炭输入框），底部主键升级 `WXUIDeepGreen()` 实心按钮，保留全部 Smoke ID。 | 保留原有校验、预估与批量提交流程。 | 模拟器单人/批量运费表单界面验证 |
| **P-02 / P-04C / P-06** | `WeChatPointsTweak/WXSettingsHubVC.m`、`WeChatPointsTweak/WXSettingsVC.m` (`WXCustomerRowCell`、`WXSettingsVC`、`WXLevelCustomersVC`、`WXMemberLevelEditor`、`WXFreightSettingsVC`、`WXCommandGuideVC`、`WXBlocksOrderVC`、`WXProtectionScopeVC`、`WXPasswordFormVC`) | 1. `WXSettingsHubVC` 卡片升级为 `24pt` continuous 与自定义分组 `UIBackgroundConfiguration` (`#FFFFFF`/`#222724`)，保留 `UIListContentConfiguration` 文本与 Smoke 检查点。<br>2. `WXSettingsVC`（客户列表模式）：顶部升级为 3 列等权 Bento (`全部客户`/`本月活跃`/`有运费余额`)；`WXCustomerRowCell` 升级为圆形首字头像 + 等级胶囊 + 底部 `WXUIBentoGridCard` 三项指标自动防裁剪 + 右侧 `48×44pt`「管理」胶囊按钮。<br>3. `WXSettingsVC`（设置枢纽健康卡，对应 `06`）：升级为 `24pt` 不透明插件信息主卡，显示插件图标、真实版本 `v0.21.4`、`rep` 身份、动态同步状态胶囊、3 列自动同步/待传/密码状态及规则摘要。<br>4. 全量二级/三级设置页（`WXFreightSettingsVC`、`WXMemberLevelEditor`、`WXLevelCustomersVC`、`WXCommandGuideVC`、`WXBlocksOrderVC`、`WXProtectionScopeVC`、`WXPasswordFormVC`、`WXSettingsVC` 折叠块）统一采用 `WXUIStylePage` + `WXUIStyleCell` + 必填表单样式与 Bento 概览。 | 未新增不存在的菜单；折叠/排序/密码校验/合并/删除/恢复出厂链路全部原样保留。 | 模拟器客户列表、设置页截图及各子编辑器表单滚动/键盘避让实测 |
| **P-07 / P-08** | `Repurchase/WXRepurchaseVC.m` (`WXRepCustomerCell`、`WXRepTodayPanel`、`WXRepDraftEditorVC`、`WXRepDetailPanel`、`WXRepTextEditorVC`、`WXRepReviewCardView`、`WXRepurchaseMainVC` 等) | 1. `WXRepTodayPanel` 底层浮卡升级为 Liquid Glass 材质（`WXUILiquidGlassView`、`24pt` 圆角、`WXUIAccent()` 按钮），`layoutSubviews` 显式同步玻璃背景帧并将「关闭」/「全部客户」触控热区提升至 `44pt` 高度。<br>2. `WXRepDetailPanel` 修复多处写死的浅色偏暗绿/深绿颜色在深色模式下对比度问题，统一替换为 `WXUIAccent()`、`WXUIAccentSurface()`、`WXUIDeepGreen()`、`WXUISecondarySurface()` 与 hairline 描边，保留全部 Smoke 校验 tag（`8203`、`8410`、`8411`、`8454`、`8603`）。<br>3. `WXRepDraftEditorVC`、`WXRepTextEditorVC`、`WXRepCustomerCell`、`WXRepurchaseMainVC` 分段控件均套用 `WXUIBackground`/`WXUISurface`/`WXMemberUI styledSegmentedControlWithItems:`。<br>4. `WXRepReviewCardView`（复购设置首页复盘卡）改造为 `24pt` 不透明卡片 + 2×2 等权 Bento 指标格，消除原版第 4 项单列高亮。 | 全部复购子页（`WXRepLibraryVC`、`WXRepModelVC`、`WXRepModelFormVC`、`WXRepAIHelpVC`、`WXRepRoleEditorVC`、`WXRepPersonaListVC`、`WXRepWebAIVC`、`WXRepMutedListVC`、`WXRepAuditVC`）已通过 `WXUIStylePage` 与共享 Theme 统一色板/间距；未改动 `selfcheck.py` 守卫结构。 | 模拟器今日浮层、作战卡双草稿、复购队列及设置页截图验收 |
| **P-09 / E-04 / E-05 / E-07** | `Repurchase/WXRepurchaseBall.m`、`WeChatPointsTweak/Tweak.m` | 1. **主界面/全局悬浮球 (`WXRepBallView`)**：圆形主体升级为 `WXUILiquidGlassView` 玻璃球体与 `WXUIAccent()` 星芒图标，保留 `highlighted` 二元逻辑、`numLabel` 橘红待跟进角标、3 秒自动贴边收起细胶囊 (`collapseBallToSide:`) 及所有拖动跟手防回弹逻辑。<br>2. **主界面长按悬浮菜单 (`WXRepBallController onLongPress:`)**：升级为紧贴球体旁侧弹出的 **Liquid Glass 浮层菜单**（对应 `07-wechat-home-floating-menu.png`），使用独立 `backdrop` 遮罩层隔离点击事件（避免点击菜单头部/间距误关闭），严格保留原有 5 个菜单项顺序、图标、触控>=48pt 与隐藏/收起回调，不与单聊菜单合并。<br>3. **客户单聊上下文菜单 (`Tweak.m`)**：继续由 `setBallTapHandler` 独立判断 `accountForChatController:` 并呈现单聊专属 ActionSheet 与快捷记账弹窗，保留原入口、菜单顺序、手势及回填逻辑。<br>4. **下单粘贴地址横幅 (`WXAddressPasteBanner` in `Tweak.m`)**：升级为顶部 Liquid Glass 圆角横幅与 `44pt` 主/次胶囊按钮，适配浅/深色文字。 | 严格保持两套悬浮菜单隔离、所有手势及主界面/单聊判断分支。 | 微信真机与模拟器验证主界面球体、侧边缩起、长按玻璃菜单与单聊上下文分支 |
| **P-10 / E-02** | `WeChatPointsTweak/WXPluginRegister.m` (`WXPluginEntryVC`)、`WeChatPointsTweak/WXSyncService.m` | 1. `WXPluginEntryVC` 跳板页由硬编码 frame 升级为 Auto Layout 居中的 `24pt` 暖极简卡片（图标徽章 + `WXUIFont` 提示文案 + 整卡可点击重试），完整保留 `hasAutoOpened`/`userClosed`/`panelClosed:` 单次自动弹出机制。<br>2. `WXSyncService presentAdminPanelFrom:` 在打开 `SFSafariViewController` 时通过安全运行时探测设置 `preferredControlTintColor = WXUIAccent()`。 | 保留全部 `WCPluginsMgr` 注册及网页后台跳转逻辑。 | 真机插件入口跳板页与网页后台配色确认 |

---

## 三、本地静态检查结果

所有检查均在完成上述最终代码修改后于 `F:\WeChatMemberCenter\member-ui-upgrade` 本地执行：
- `python tools/selfcheck.py`：通过，**0 项错误，0 项警告**。
- `node tools/test-weekly-ranking.js`：通过（周榜全流程、CSV 兼容与 R2/H2 回归断言全部通过）。
- 全量 `.h`/`.m` Objective-C 语法定界符与类声明配对脚本检查（覆盖 `WeChatPointsTweak/` 与 `Repurchase/` 共 **58 个文件**）：**0 项括号不平衡或孤立类声明**。
- 全局属性引用核查：无残留对已重构旧属性（如 `tierBar`、`periodSwitch` 等）的外部调用。

## 四、审查中发现并同步修复的关键缺陷
1. **`WXUIBentoGridCard` 重排销毁附加页脚缺陷（严重）**：原实现将 `WXMemberCustomerVC` 的 `freightExpiry`（Smoke 断言 ID `customer-header-freight-expiry`）与 `WXSettingsVC` 的「按累计采购米数自动判级」直接插入 `gridStack`，首次布局重排时会清空 `gridStack` 导致节点丢失。已改为独立 `footerContainer` + `setFooterView:`，彻底隔离重排。
2. **嵌入式 Bento 卡片缩进与深色边框泄漏**：`WXCustomerRowCell` 与设置健康卡内嵌 `WXUIBentoGridCard` 原带 `16pt` 外边距且在深浅切换时被 `traitCollectionDidChange:` 重新绘制边框。已新增 `embedded` 模式并复用静态 `NSNumberFormatter`。
3. **iOS 26 SDK 编译兼容隐患**：将 `WXUICreateLiquidGlassEffect` 的 `@available(iOS 26.0, *)` 改为运行时 `operatingSystemVersion.majorVersion >= 26` + `NSClassFromString(@"UIGlassEffect")`，避免 Xcode 16.4 产生任何 SDK 版本告警。
4. **触控热区与手势隔离**：将 `WXMemberUI styledSegmentedControlWithItems:` 与 `WXRepTodayPanel`「关闭」「全部客户」按钮触控高度补齐至 `>= 44pt`；`WXRepurchaseBall` 长按浮层拆出独立 `backdrop` 遮罩层，避免点击菜单头部或缝隙触发误关闭。
5. **复购数值排版与深色适配**：`WXRepMetricCard`、`WXRepBoardCard` 补齐等宽数字与单行自适应防截断，`WXRepTheme stateSoft:` 与 `emptyStateWithFrame:` 升级为深色安全动态色。
6. **模拟器设备枚举与启动稳定性**：`tools/run-member-center-smoke.sh` 恢复直连 `simctl launch`、放宽 `xcrun` 上限并补齐失败诊断收集。
7. **基于真机/模拟器首轮实拍图的 6 项精修**：
   - 客户列表 `WXCustomerRowCell` 重构为 `02-customer-list.png` 风格紧凑等宽指标条，等级胶囊 `WXUIStatusPill` 固定抗压缩与抗拉伸；
   - 工作台「经营概览」右侧状态胶囊补弹性占位，保持紧凑自宽；
   - 新增 `WXUIConfirmModalVC`（24pt 圆角卡片 + 左对齐键值/分行信息块 + Liquid Glass 关闭钮 + 等宽 48pt 操作钮），替换批量发放/运费指令/全量重推/撤销流水等系统 `UIAlert` 确认弹窗；
   - `WXUIBentoMetricView` 指标标题支持单行自适应缩字（非 AX 下），解决工作台「本月积分净增」与客户详情「本机本月采购」折行错位；
   - 客户详情升级进度条下方「还差 390 米升至『银牌会员』」与福利标签单行自适应对齐；
   - 会员设置健康卡副标题改为紧凑「版本 v0.21.4 · 未配密钥」并单行自适应防折行。

## 五、待用户授权后在 ARM Runner 完成的验收事项
1. **单次 ARM64 构建与模拟器实跑**：经用户明确授权推送分支 `ui/member-design-upgrade` 后，仅用 `macos-15` (ARM) 触发一次 `build-arm64.yml`，验证编译、未签名 `WeChatMemberCenter.dylib` 产出、全部 `MemberCenterSmoke.m` 断言（含 `verifyBentoMetricLayout` 六档数值三宽度校验）并下载真实运行截图，见 [`UI_TEST_REPORT.md`](./UI_TEST_REPORT.md)。
2. **实机专项确认**：
   - iOS 26 真机上 `UIGlassEffect` 实际折射视觉及低版本 iOS（14～25）`UIBlurEffect` 回退渲染效果；
   - 真机微信主界面悬浮球旁 Liquid Glass 长按菜单弹出坐标、旋转适配与单聊 `ActionSheet` 隔离手感；
   - 真机 Dynamic Type AX5 超大字号滚动与窄屏无截断实拍。
