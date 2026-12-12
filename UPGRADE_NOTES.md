# 微信会员插件 UI / 打开逻辑 / 功能升级说明（v0.21.4 R5+R6 终版）

## 一、R5 视觉与体验大收口（已完成）

1. **复购管家列表与作战卡体验升级（`Repurchase/WXRepurchaseVC.m`、`WeChatPointsTweak/Tweak.m`）**
   - 客户列表 `WXRepCustomerCell` 升级为 16pt 圆角白卡 + 36pt 圆角首字头像 + 柔和状态胶囊，去掉生硬全宽黑线分隔。
   - 列表支持**左滑快捷操作**：`已联系`（绿）一键标记今日已跟进、`延后7天`（琥珀）一键延后免打扰，免点进详情。
   - 复购作战卡点「去聊天」时，自动把当前话术（优先已复制/编辑的草稿）同步预填进对应客户的微信聊天输入框并弹出轻 Toast 提示（仍同步写入剪贴板兜底，绝不自动发送）。
   - 复购话术库分组胶囊与免打扰名单升级为 `#07C160` 翡翠绿体系，免打扰行右侧增加绿色 `恢复` 胶囊。

2. **单聊透明毛玻璃抽屉进阶升级（`WeChatPointsTweak/Tweak.m`）**
   - **下单顺手抵扣运费**：客户有可用运费余额时，下单页自动出现「顺手抵扣运费」开关 + 金额输入 + `全抵` 按钮，一笔同时完成下单入账与运费抵扣，并自动合并通知文案填入输入框。
   - **底部新增 `贴地址` 按钮**：在单聊抽屉里点一下即可直接解析剪贴板中的收货人、手机号与省市地址入档，并弹轻 Toast 反馈。
   - 快捷米数/金额胶囊增加选中态高亮；长店名独占头部首行，不再挤压等级胶囊。

3. **客户详情 4 个明细子页重构 + Bug 修复（`WXMemberCustomerVC.m`、`WXPointsStore.h/.m`）**
   - `WXPointsRecord` 补齐 `stamp` 字段，根治 `WXCustomerRecordsVC` 跨月补录退货按月分组错分到“操作当月”的 Bug，并给每个月分组头补充净采购/净积分汇总。
   - 采购记录、积分账户、推荐伙伴、客户运费账户全部升级为统一账单式左右分栏排版；客户运费账户顶部 3 张零散卡片合并为 1 张紧凑账户卡。
   - 客户详情身份卡右上角新增 **`记一笔`** 绿色主胶囊（直拉该客户透明记账抽屉）；收货信息卡右上角新增 **`复制`** 一键复制收货人+电话+地址。

4. **客户管理列表升级 & 合并「快速找客户」（`WXSettingsVC.h/.m`、`WXMemberWorkbenchVC.m`）**
   - 删除重复的 `WXQuickCustomerSearchVC`，工作台顶部搜索直接打开「客户管理」并自动聚焦搜索框。
   - 客户管理列表顶部新增**快捷筛选胶囊**（`全部` / `本月开单` / `有运费`）与**排序切换**（`按积分` / `按累计米数` / `按本月净采购` / `按运费余额`）。
   - 工作台「本月积分」改称「本月净增分」避免歧义；「云端同步」改为一键直接触发双向同步。

---

## 二、R6 设置瘦身、全量备份与彻底清理（已完成）

1. **一键全量打包备份与换机导入（`WXPointsStore.h/.m`、`WXSettingsVC.m`）**
   - 在「常用设置 → 数据与安全」新增 **「全量打包备份与迁移」**：一键导出单个 `.wxbackup` 二进制包（含主账本、合并映射、待发认领码、运费补贴账户、复购跟进记录/话术/人设、全部插件设置及月度目标偏好），支持系统分享存至文件/微信。
   - 支持从 `.wxbackup` 文件一键导入还原（导入前强制严格密码校验并自动留存当前账本备份，导入后自动重载全部模块并刷新界面）。

2. **批量运费历史记录与名单 UI 升级（`WXFreightStore.h/.m`、`WXFreightFormVC.h/.m`、`WXSettingsVC.m`）**
   - 新增 `WXFreightBatchHistoryVC`（入口：运费补贴管理 → `批量操作记录`），随时回看历史批量发放/扣除明细并补复制逐人通知草稿；运费补贴管理顶部两卡合并为 1 张紧凑总览卡。
   - 批量运费「手动选择客户 / 预览名单」升级为双行卡片 + 灰底指标条。

3. **全面清除彩虹杂色与公共交互收口（`WXSettingsVC.m`、`WXRepurchaseVC.m`、`WXMemberUI.h/.m`、`WXUIHelper.m`、`WXPluginRegister.m`）**
   - 清理 `WXSettingsVC.m` 全部 46 处与 `WXRepurchaseVC.m` 全部 12 处旧式杂色系统色，全插件统一归口到 `#07C160` 4 色语义体系。
   - 新增全局轻 Toast（`WXMemberUI showToast:`）；认领码与会员专链弹窗补齐 **`填入当前聊天框`** 按钮；统一微信插件跳板页文案为「会员工作台」。

4. **彻底清理历史死代码与未编译文件**
   - 删除未编进 `Makefile` 的小智残留文件（9 个文件：`WXXiaozhiCard.h/.m`、`WXXiaozhiSession.h/.m`、`tools/*xiaozhi*`）。
   - 删除已废弃且无入口的历史页面类（7 个类：`WXFreightBatchNoticesVC`、`WXRepTodayPanel`、`WXRepTemplateEditVC`、`WXRepModelVC`、`WXRepModelFormVC`、`WXRepAIHelpVC`、`WXRepRoleEditorVC`）。
   - 同步更新 `tools/selfcheck.py` 与 `tools/MemberCenterSmoke.m`（并新增全量备份往返、批量历史记录、`stamp` 字段与聚焦搜索回归测试）。


## 三、R5+R6 二次全量逐模块体检与修复（Final 版）

- **P0 编译阻断修复**：修复 `WXMemberCustomerVC.m` 合并/删除确认文案中的 4 处未转义换行字面量。
- **全量备份导入安全加固**：`WXSettingsVC.m` 等待 `UIDocumentPickerViewController` 退场后再弹确认框，彻底避免静默无法弹窗；`WXPointsStore.m` 严格校验 `.wxbackup` 内部 `records` 数组结构、清洗悬空别名、预先反序列化校验 `freightData`/`settingsData` 合法性后再原子落盘。
- **客户详情实时刷新与模态删客闭环**：`WXMemberCustomerVC.m` 监听主账本落盘通知 `WeChatPointsDataFileDidUpdateNotification`（详情页点「记一笔」后即时刷新）；模态弹窗状态下删客自动 dismiss 关闭页面；合并目标客户改为可搜索列表 `WXMergeTargetPickerVC`。
- **单聊「贴地址」全格式解析与新客建档**：`Tweak.m` 升级 `WXParseClipboardShippingFields` 同时兼容「收货人/电话/地址」标签格式与顺丰地址格式；`WXPointsStore updateShipping:` 支持为尚未下单的新客自动建档落盘；详情页进抽屉点「档案」直接收起避免页面套娃；下单顺手抵扣运费失败时弹出清晰轻 Toast 提示。
- **Emoji 头像安全**：新增 `WXUIFirstCharacter` 按完整字符簇（`rangeOfComposedCharacterSequenceAtIndex:0`）截取首字，替换全库 4 处 `substringToIndex:1`，杜绝 Emoji 开头客户名乱码。
- **排版与 iPad 兼容收口**：详情页展开流水统一按 `record.stamp`（北京时间）展示实际发生时间；复购编辑草稿后同步刷新 `lastCopiedDraftText`；修复浅灰背景未选中筛选胶囊底色隐身问题；客户列表缓存月度净采购避免搜索击键重复全库扫表；长按毛玻璃红点角标补齐左右内边距；全库补齐所有 `ActionSheet` 的 `popoverPresentationController` 锚点并清理剩余 4 处死方法/死分支。
