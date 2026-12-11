# UI_TEST_REPORT.md — 微信会员管理插件 UI/UX 升级验收报告（本地审查与待实跑清单）

> **工作树**：`F:/WeChatMemberCenter/member-ui-upgrade`  
> **分支 / 基线**：`ui/member-design-upgrade`（基于 `5426452`，版本声明 `v0.21.4`；已保留本地备份标签 `backup/member-ui-stable-v0.20.7`、`backup/member-ui-preview-v0.21.4`）  
> **报告阶段**：Windows 本地静态检查、逻辑回归与代码审查已完成；**尚未推送远端、尚未触发 GitHub Actions ARM 构建与 iPhone 模拟器实跑**（等待用户明确授权）。

---

## 一、本地自动化测试与静态检查结果

| 检查项 | 执行命令 / 范围 | 结果 | 说明 |
| --- | --- | --- | --- |
| 复购与主插件红线自检 | `python tools/selfcheck.py` | **通过**（0 错误，0 警告） | 覆盖只读主数据、零耦合、悬浮球 `WXRepPassWindow` 事件穿透、3 秒自动缩边、跟手甩动、AI 降级链、版本号一致与括号配对 |
| 周榜 / 月榜 / 年榜单元测试 | `node tools/test-weekly-ranking.js` | **通过** | 覆盖 CSV 兼容、跨周边界、退货净米数、奖励积分隔离、脱敏与 R2/H2 回归断言 |
| 全量 Objective-C 定界符与类实现审查 | `WeChatPointsTweak/` + `Repurchase/` 全部 `.h`/`.m` | **通过** | 0 项括号不平衡、0 项孤立类声明、0 项残留已删除旧属性引用 |
| 空白与行尾格式检查 | `git diff --check` | **通过** | 无冲突标记与非法尾随空白 |

---

## 二、设计规范与核心约束逐项核对（代码级审查）

| 验收维度 | 核对结果 | 代码落点与说明 |
| --- | --- | --- |
| **全局色彩规范**（浅 `#F5F3EE`/`#FFFFFF`/`#527565`，深 `#141716`/`#222724`/`#A5C3B1`） | 已落实（待实跑截图确认） | `WXMemberUI.m` 语义动态色 Token，`WXRepTheme.m` 复用共享 Token 且将 `accentSoft`/`stateSoft:`/`emptyStateWithFrame:` 升级为深色安全色 |
| **排版、圆角与间距**（34/20/15-17/24-32/13pt，24pt 卡片圆角，20pt 页边距，12pt/28pt 间距，>=44×44pt 触控） | 已落实（待实跑截图确认） | `WXMemberUI.m` 统一尺度常量；分段控件及 `WXRepTodayPanel`「关闭」「全部客户」按钮均补齐至 `>= 44pt` 触控高度 |
| **Liquid Glass 交互层与旧 iOS 兼容** | 已落实（待真机/模拟器确认） | `WXUILiquidGlassView` 通过 `operatingSystemVersion.majorVersion >= 26` + `NSClassFromString(@"UIGlassEffect")` 动态探测，iOS 14–25 自动回退 `UIBlurEffectStyleSystemChromeMaterial`/`SystemUltraThinMaterial`；普通内容卡片保持不透明 |
| **文案与等权指标修正**（「累计采购」非「累计采数」，等权不高亮单项） | 已落实 | `WXMemberWorkbenchVC.m` 双 Bento 卡片 6 项指标全部同权同色，`WXMemberCustomerVC.m`、`WXWeeklyShopExportVC`、`WXRepReviewCardView` 均等权展示 |
| **双场景悬浮球严格隔离**（微信主界面 vs 客户单聊） | 已落实（待微信真机确认） | `WXRepurchaseBall.m` 仅负责全局悬浮球与主界面 Liquid Glass 长按菜单（独立 `backdrop` 防误关）；`Tweak.m` 的 `setBallTapHandler` 完整保留单聊上下文识别、菜单顺序与快捷记账弹窗 |
| **数字排版专项优化**（`100` ～ `100,000,000` 及小数同行不折断） | 代码与 Smoke 断言就绪（待模拟器实跑） | `WXUIBentoMetricView` + `WXUIBentoGridCard`（单行等宽 + 3/2/1 列动态重排）；`WXRepMetricCard`/`WXRepBoardCard` 同步升级等宽自适应缩放；`MemberCenterSmoke.m` 已新增 `verifyBentoMetricLayout` 覆盖 6 档数值 × 3 种卡片宽度（`280/335/390pt`） |
| **既有业务与 Smoke 标识零破坏** | 已核对 | 完整保留全部数据库、积分/米数/等级/运费核算、快捷指令、`WXAppLock` 密码流程及全部 Smoke `accessibilityIdentifier`（已修复 `customer-header-freight-expiry` 在 Bento 重排时可能被清除的缺陷） |
| **禁止事项核查**（无新增业务、无假数据、无品牌名、无小智耦合） | 已通过 | 未写入设计图模拟数据，未改动业务规则，小智相关代码严格排除 |

---

## 三、页面与四态覆盖检查矩阵（P-01 ～ P-10）

| 页面 ID | 页面名称 | 正常态 | 空数据态 | 加载 / 同步态 | 错误 / 降级态 | 超长文本 / 大字号 |
| --- | --- | --- | --- | --- | --- | --- |
| **P-01** | 会员工作台 (`WXMemberWorkbenchVC`) | 双 Bento 卡 + 分组列表 | 0 客户显示 `0 人/米/分`，无待补发认领码自动隐藏该行与分割线 | 异步账本 `ledgerGeneration` 防覆盖，同步中胶囊与副标题 | 未配密钥/待传积压琥珀胶囊 + 失败弹窗 | AX 类别切竖排，Bento 切 2/1 列 |
| **P-02** | 客户管理列表 (`WXSettingsVC customersOnly`) | 顶部 3 格 Bento + 客户卡 +「按等级」+「管理」 | 空列表 / 搜索无匹配 | 本地即时读取（不适用） | 运费余额不可读显示 `—` | `WXCustomerRowCell` 嵌入式 Bento 自动重排，多行姓名不截断 |
| **P-03** | 客户详情 (`WXMemberCustomerVC`) | 身份卡 + 核心 Bento + 节奏 Bento + 4 快捷操作 + 4 分组 | 无流水 / 无跟进 / 无补贴空文案 | 云端月榜「正在查月榜」 | 月榜失败降级「商城月榜暂不可用」回退本机本月（不回退总榜） | `quickBar` 窄屏/AX 切 2×2，`setFooterView:` 保底有效期标签 |
| **P-04A~E** | 收货导入 / 运费表单 / 等级编辑 / 文案编辑 / 密码表单 | 24pt 卡片 + 必填 `*` 输入条 + `WXUIDeepGreen` 主键 | 空粘贴 / 空内容拦截 | 本地即时提交 | 无效金额 / 重复门槛 / 旧密码错误弹窗 | `WXUIInstallForm` 键盘避让 + 滚动自适应 |
| **P-05** | 商城榜单 (`WXWeeklyShopExportVC`) | 顶部 3 格 Bento + 周/月/年胶囊 + 金银铜榜单卡 | 图标化「所选时间段暂无净采购记录」 | `UIActivityIndicatorView`「正在统计周期榜单…」 | CSV 导出失败弹窗 | 单行右对齐等宽米数防挤压 |
| **P-06A~D** | 会员设置枢纽与全部二级/三级设置页 | 24pt 健康英雄卡（真实版本 `v0.21.4`）+ 分组列表 | 空日志 / 空模板 / 无推荐记录 | 同步状态异步刷新 | 重置 / 清空二次确认与密码校验 | `WXUIStyleCell` 多行自适应与 Dynamic Type |
| **P-07 / P-08** | 复购今日浮层、复购队列、作战卡与全部复购子页 | Liquid Glass 今日浮层 + 统一色板作战卡 + 2×2 等权复盘卡 | `WXRepTodayEmptyReason()` 四因自解释空态 | AI 生成中状态提示 | AI 报错四级降级本地话术 | 等宽防截断指标卡 + `>=44pt` 浮层按钮 |
| **P-09** | 双上下文悬浮球与菜单（`WXRepurchaseBall` / `Tweak.m`） | 主界面玻璃球 + 旁侧玻璃菜单；单聊独立菜单 | 0 待跟进隐藏红点 | 实时快照刷新 | 异常 `@try/@catch` 防崩微信 | 菜单项 `>= 48pt` 且支持窄屏居中回退 |
| **P-10** | 插件跳板页与网页后台 (`WXPluginEntryVC` / `SFSafariViewController`) | 24pt 暖极简居中卡片；Safari 主题绿控件色 | 无效 URL 防护 | 「正在打开会员工作台…」 | 取消密码验证后点击卡片重试 | Auto Layout 居中多行自适应 |

---

## 四、待执行验收项（需用户授权后单次 ARM Runner 运行）

1. **ARM64 正式编译**：在 `macos-15` ARM runner 上编译未签名 `WeChatMemberCenter.dylib`（验证 Xcode 16.4 零报错、零 `UIGlassEffect` 符号链接问题）。
2. **iPhone 模拟器全量冒烟测试**：运行 `tools/run-member-center-smoke.sh`（已放宽 `simctl list` 超时至 90s 并增强诊断输出），验证：
   - `verifyBentoMetricLayout`：`100`、`10,000`、`100,000`、`1,000,000`、`10,000,000`、`100,000,000` 在 `280/335/390pt` 下全部同行不截断；
   - 核心页面截图（`05-member-ledger`、`14-workbench`、`16-customer-list`、`19-member-levels`、`22-customer-freight`、`27-freight-batch`、`28-freight-confirm` 等）视觉核对；
   - 所有既有业务与导航断言全绿。
3. **微信真机体验验证**：待下载体验版 `.dylib` 签名后，在真机确认浅/深色模式、iOS 26 玻璃折射与低版本毛玻璃降级、微信主界面 vs 单聊悬浮球隔离手感及 AX 大字号滚动体验。
