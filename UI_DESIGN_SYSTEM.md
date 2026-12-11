# UI_DESIGN_SYSTEM.md — 微信会员管理插件设计规范（Apple Native · Warm Minimalism · Liquid Glass）

> **目标**：在不改变任何既有业务规则、导航路径与本地/云端契约的前提下，将 `WeChatPointsTweak` 与 `Repurchase` 全部界面统一为温暖极简、原生苹果质感的 UIKit 设计系统，并完整支持浅色 / 深色模式、Dynamic Type、多屏宽自适应及 Liquid Glass 交互层。

---

## 1. 色彩系统（Semantic Color Tokens）

| Token 名称 | 浅色模式 (Light) | 深色模式 (Dark) | 用途说明 |
| --- | --- | --- | --- |
| `WXUIBackground()` | `#F5F3EE` | `#141716` | 页面底色（温润纸白 / 深炭墨绿底） |
| `WXUISurface()` | `#FFFFFF` | `#222724` | 主内容卡片底色（**必须不透明**、清晰克制） |
| `WXUISecondarySurface()` | `#ECE9E2` | `#2C322E` | 次级嵌套区块、输入框底、分段胶囊轨道 |
| `WXUIAccent()` | `#527565` | `#A5C3B1` | 全局品牌主色（图标、激活状态、主数字点缀、开关/按钮） |
| `WXUIDeepGreen()` | `#527565` | `#2C4339` | 主 CTA 实心按钮底、强调胶囊/深色英雄底（深色下保持白字高对比度） |
| `WXUIAccentSurface()` | `#527565` @ 12% | `#A5C3B1` @ 16% | 状态胶囊底、图标圆形/圆角衬底、轻强调提示框 |
| `WXUILabelPrimary()` | `UIColor.labelColor` (`#1C1E1D` 等效) | `UIColor.labelColor` (`#F2F4F3` 等效) | 大标题、卡片主文本、统计大数字 |
| `WXUILabelSecondary()` | `#6C736F` (或 `secondaryLabelColor`) | `#9EA6A1` | 指标标题、副标题、辅助说明 |
| `WXUISeparator()` | `rgba(28,30,29,0.08)` | `rgba(255,255,255,0.10)` | 列表细分割线、输入框细描边 (`0.5pt`) |
| `WXUIHonor()` / Gold | `#B6892C` | `#E8C476` | 榜单前三名与高级会员等级标签 |
| `WXUIWarning()` | `#D97B29` | `#F0A35C` | 待同步 / 临门冲级 / 温和警示 |
| `WXUIDanger()` | `#C94B43` | `#EC7870` | 删除 / 清空 / 退货等破坏性操作 |
| `WXRepTheme accent` | `#F26A3D` (`WXRGB(242, 106, 61)`) | `#F26A3D` / `#FF8359` | **静态检查合规锚点**：仅用于极少数高优先级提醒角标与 `selfcheck.py` 兼容，核心主色调与控件统一使用 `WXUIAccent()` (`#527565` / `#A5C3B1`) |

> **禁止事项**：卡片内部**不得**滥用高饱和渐变或厚重阴影；禁止突出显示某一指标而弱化其他等权指标（`01-workbench.png`、`03`、`05` 的 Bento 指标全等权）。

---

## 2. 排版与数字规范（Typography & Tabular Numerals）

所有字体均通过 `UIFontMetrics` 支持 **Dynamic Type**（`adjustsFontForContentSizeCategory = YES`）：

| 层级 | 基础字号 | 字重 | `UIFontTextStyle` 映射 | 用途 |
| --- | --- | --- | --- | --- |
| 页面大标题 | `34pt` | Bold | `UIFontTextStyleLargeTitle` | 一级工作台 / 独立页顶栏大标题 |
| 板块标题 | `20pt` | Semibold/Bold | `UIFontTextStyleTitle3` | 经营概览、常用业务、排行明细等分区标题 |
| 统计数字 (Bento) | `24pt`～`32pt` 自适应 | Bold + Monospaced Digit | `UIFontTextStyleTitle2` / `Title1` | Bento 卡片数值与同行单位 |
| 卡片正文 / 行标题 | `15pt`～`17pt` | Regular / Semibold | `UIFontTextStyleBody` / `Headline` | 列表主标题、客户名、操作文案 |
| 辅助说明 / 单位 | `13pt` | Regular / Medium | `UIFontTextStyleFootnote` | 指标标题、副标题、提示语、时间 |

### 单行数字 + 单位与极端数值防截断规则
1. **同行显示**：数值与单位（如 `100,000,000 米`、`¥12,345.60`、`100 分`）必须组合在同一 `NSAttributedString`（或紧密水平不折行布局）中：`numberOfLines = 1`、`adjustsFontSizeToFitWidth = YES`、`minimumScaleFactor = 0.55`、`allowsDefaultTighteningForTruncation = YES`、`lineBreakMode = NSLineBreakByClipping`（拒绝中部/尾部省略号 `...`）。
2. **等宽数字**：数值部分使用 `[UIFont monospacedDigitSystemFontOfSize:base weight:UIFontWeightBold]`，单位部分使用较数值小一阶字号（如 `13pt`～`14pt` Semibold，`secondaryLabelColor` 或同色微弱化）同基线对齐。
3. **跨量级覆盖**：每个 Bento 指标组件均支持 `100`、`10,000`、`100,000`、`1,000,000`、`10,000,000`、`100,000,000`、小数米数/金额（`81.7`、`9999.99`）在 3 列横排下完整展示；当屏宽 `< 360pt` 或开启无障碍大字体（`UIContentSizeCategoryIsAccessibilityCategory`）时，自动从 3 列横排重排为 2 列或纵向堆叠（**卡片布局重构，而非整页等比缩字**）。

---

## 3. 空间尺度与屏幕自适应（Layout & Geometry）

| 参数 | 基准值 (390pt 标准屏) | 窄屏自适应 (`< 360pt`) | 说明 |
| --- | --- | --- | --- |
| 页面左右留白 (`WXUIPageInset`) | `20pt` | `16pt` | 统一外边距 |
| 卡片圆角 (`WXUICardRadius`) | `24pt` (`kCACornerCurveContinuous`) | `20pt` | 内容主卡片圆角 |
| 控件 / 内嵌块圆角 (`WXUIControlRadius`) | `14pt`～`16pt` | `12pt`～`14pt` | 输入框、行动按钮、网格按钮 |
| 卡片间距 (`WXUISpacing`) | `12pt` | `10pt` | 同板块内卡片间距 |
| 板块间距 (`WXUISectionSpacing`) | `28pt` | `22pt` | 不同业务板块垂直间距 |
| 最小触控尺寸 (`WXUIMinimumTarget`) | `44 × 44pt` | `44 × 44pt` | 所有按钮、图标、关闭、切换控件硬下限 |
| 视觉信息层级 | `<= 3` 层 | `<= 3` 层 | 页面底 → 不透明卡片 → 轻量标签/底块 |

---

## 4. Liquid Glass 交互层规范

遵循「**内容层清晰不透明，交互悬浮层采用 Liquid Glass**」的苹果原生原则：

### 4.1 兼容性实现（无旧 SDK 编译风险）
通过封装 `WXUILiquidGlassView`（位于 `WXMemberUI.h/.m`）统一提供运行时适配：
- **iOS 26+ (运行时探测)**：通过 `NSClassFromString(@"UIGlassEffect")` 与 `performSelector:`/`NSInvocation`（`effectWithStyle:`）创建原生 `UIGlassEffect` 并配合 `UIVisualEffectView` 实现真 Liquid Glass 动态折射高光；不硬编码未公开于 Xcode 15/16 SDK 的静态符号，保证 GitHub Actions 当前 SDK 零报错编译。
- **iOS 14 ～ 25 回退**：使用 `UIBlurEffectStyleSystemChromeMaterial`（导航/弹窗）或 `UIBlurEffectStyleSystemUltraThinMaterial`（悬浮球/胶囊），叠加 `0.5pt` 镜面高光描边（浅色 `white 0.55`，深色 `white 0.14`）及极轻环境阴影（`radius 12–18`, `opacity 0.08`）。

### 4.2 应用部位
1. **导航栏按钮与独立页关闭按钮**：顶部 `44 × 44pt` 触控区内的 `36pt` 圆形 Liquid Glass 按钮（`<` 返回、`X` 关闭、`...` 更多），遵循参考图 `01`/`03`。
2. **自定义浮动操作菜单 & 确认弹层**：参考图 `03` 中的「操作」底栏卡片与「确认...」模态确认框、参考图 `04` 的浮动卡片头部装饰。
3. **微信悬浮球与主界面悬浮菜单（`07-wechat-home-floating-menu.png`）**：
   - **主界面悬浮球**：圆形 Liquid Glass 玻璃球 + `#527565`/`#A5C3B1` 核心图标 + 极简数字提醒角标（保留贴边 3 秒自动缩为胶囊及手势物理守卫）。
   - **主界面悬浮菜单 / 快捷面板**：以 Liquid Glass 圆角弹出面板呈现，保留原有菜单入口、图标、顺序与触控反馈，**严禁与客户单聊上下文菜单合并**。
   - **客户单聊悬浮球菜单**：保持原有的私聊客户识别条件、原有单聊 3 项操作顺序与快捷记账弹窗逻辑，同步套用相同的视觉材质与字体配色。

---

## 5. 可复用组件清单（Shared UI Components）

均封装于 `WeChatPointsTweak/WXMemberUI.h/.m` 并向 `Repurchase/WXRepTheme.h/.m` 共享核心 Token：

1. **`WXUILiquidGlassView` / `WXUIGlassButton`**：自适应 iOS 26 UIGlassEffect 与系统原生模糊材质的交互容器与圆形/胶囊按钮。
2. **`WXUIBentoMetricView`**：等权 Bento 统计单元（顶部 SF Symbol 图标 + 中部 `13pt` 标题 + 底部单行自适应等宽数字+单位）；支持动态切换横/竖或重排。
3. **`WXUIBentoGridCard`**：承载 2～3 枚等权 `WXUIBentoMetricView` 的 `24pt` 圆角不透明卡片（可带柔和细分隔线或纯留白对齐）。
4. **`WXUISectionHeaderLabel`**：`20pt` Bold 板块大标题，带 `UIAccessibilityTraitHeader`。
5. **`WXUICapsuleSegmentedControl` / 统一样式 `UISegmentedControl`**：用于 `周榜/月榜/年榜`、模式切换的胶囊切换条。
6. **`WXUIStatusPill`**：状态胶囊（如绿色「云端双向已连」、金色等级 `LV3`、警示琥珀胶囊）。
7. **`WXUIPillField` / `WXUILabeledInputCard`**：`04-customer-editor.png` 风格的表单输入条（微灰/深炭描边底、明确 `*` 必填提示与字数统计）。
8. **`WXUIPagePresenter` 防重复防叠加工具**：防连点重复 `presentViewController` 或叠加弹框。

---

## 6. 静态检查与冒烟约束（Invariants）

- 必须保留 `tools/selfcheck.py` 全部既有校验项：
  - `WXRepTheme.m` 保留 `WXRGB(242, 106, 61`、禁用旧青绿 `WXRGB(31, 111, 92` / `WXRGB(232, 131, 74`、保留 `WXRepMetricCard`、`WXRepBoardCard`、`boardCardWithValue`。
  - `WXRepurchaseBall.m` 保留 `BOOL highlighted`、`WXRepPassWindow`、`initWithWindowScene`、`collapseBallToSide:`、`fireCollapseWithToken`、`rescheduleAfterInteraction`、`kCollapseDelay = 3.0`、`panFromCollapsed`、`panFlung >= 2`、`等待计时` 等全部缩边与穿透机制。
  - `WXRepurchaseVC.m` 保留 `WXRepHistoryStampText`、`WXRepTodayEmptyReason`、`rowWidth = cardW - 2 * pad`、`@"follow-up-ai-action"` 位于 `actionWithTitle:@"查看判断依据"` 之前、零微信私有类名耦合。
- 必须保留 `tools/MemberCenterSmoke.m` 使用的全部 `accessibilityIdentifier` 与核心标题。
