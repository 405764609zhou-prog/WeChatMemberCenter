# 微信会员插件 UI / 打开逻辑 / 功能升级说明（v0.21.4 R2 完整版）

## 一、核心升级摘要（第一轮 + 第二轮全量合集）

### 1. 视觉与排版系统全面重构（微信翡翠绿 `#07C160` + 苹果原生清爽层次）
- **色彩与卡片材质**：页面底色升级为 `#F2F2F7`（深色 `#000000`），卡片纯白 `#FFFFFF`（深色 `#1C1C1E`），全局主色统一为 `#07C160`（深色 `#2BD974`），去除 Bento 卡片内“白卡套灰盒”的沉闷感，改用通透留白与 `0.5pt` 极细分割线。
- **整行数字字号联动**：`WXUIBentoGridCard` 在 3/2/1 列自适应重排时统一计算同行字号，保证同行三个数字同字号、同基线（兼容 `100` ~ `100,000,000` 极窄屏不截断）。
- **统一 34×34pt Squircle 图标与 4 色业务语义**：核心业务/运费绿、客户/同步蓝、等级/榜单金、跟进/待办琥珀、系统设置中性灰。
- **工作台首屏减压**：顶部全局秒搜客户条 + 单卡紧凑「本月 / 累计」切换 + 首屏 4 格高频捷径（客户管理 / 今日跟进 / 批量运费 / 商城榜单），彻底清理未挂载死代码。
- **客户列表与客户详情第二轮精修**：
  - 客户列表 `WXCustomerRowCell` 重构为清晰双层结构（上层 40pt 圆角首字头像 + 姓名 + 等级胶囊 + 标签，下层等宽三列指标条：累计采购 / 可用积分 / 运费补贴），顶部概览文案统一为「全部客户 / 本月开单 / 有运费余额」，搜索框补齐手机号检索。
  - 客户详情页 `WXMemberCustomerVC` 统一本月净采购口径（使用北京时间自然月 `monthlyMeterBreakdownForDate:`，跨月补录退货计算准确），云端月榜刷新通过 `WXUIBentoMetricView` 保持整行字号联动，精简节奏卡单位并将「本月采/退、均单、复购周期」规整至卡片页脚。

### 2. 打开逻辑与单聊透明毛玻璃风格
- **悬浮球 0ms 响应 + 收起态一点直达**：移除单击等待双击的 0.3s 延迟；侧边收起态单击一步唤回并直接打开对应面板。
- **客户单聊透明毛玻璃浮层抽屉（`WXChatQuickDrawerVC`）**：采用 Liquid Glass 浮空大圆角毛玻璃面板 + 半透明内嵌卡片 + 镜面高光描边，聊天记录在底下半透可见；拖拽关闭手势严格限定在顶部把柄与身份区（不与内容滚动冲突）；补齐 iOS 15+ `keyboardLayoutGuide` 与 iOS 14 键盘避让，所有数字/小数键盘均挂载「完成」收起工具条；一键切换「下单 / 退货（含实际日期）/ 运费（增/扣）/ 调积分（加/扣/兑）」，支持纯整数校验、防连点锁、短时重复记账提醒，提交后自动填入通知草稿。
- **防重复叠弹工作台**：已在插件页面内再点悬浮球不会叠加第二层工作台。
- **管理密码会话免密与严格分级**：常规打开工作台支持 15 分钟会话免密（退后台自动失效）；批量发/扣运费、撤销流水、删除客户、清空数据、恢复出厂、恢复备份、导出榜单等敏感操作统一走 `verifyStrictlyWithCompletion:` 强制二次输密。

### 3. 批量发放 / 扣除运费补贴（五选一 + 同日防重复）
- 支持 **增加补贴 / 扣除补贴** 切换（扣除模式自动隐藏有效期、按到期先后扣至 ¥0.00、余额为 0 自动跳过）。
- **发放对象五选一**：所有客户、当月已开单（本月净采购 `采购 - 退货 > 0`）、当月未开单（`≤ 0`）、指定会员等级（多选带实时人数）、手动选择客户（搜索 + 等级筛选 + 全选）。
- **带采购/退货明细的预览名单**：逐人标注本月采购米数、本月退货米数、净采购米数与当前运费余额。
- **同日防重复保护**：`WXFreightStore` 记录批次时间戳并提供 `sameDayDuplicateBatchForKind:customers:cents:at:`；同一天对相同客户集合、相同增减类型与金额再次操作时，预览弹窗显著标红警告（列出上次时间、人数、总额）并强制二次严格密码确认（未设密码时追加二次弹窗确认）。

### 4. 排行榜手机端真实姓名展示
- 手机端「商城榜单」（周榜 / 月榜 / 年榜）直接显示真实客户名，点击上榜客户直达客户详情；导出给网页后端的 CSV 仍保留商城后台脱敏口径。

### 5. 深度 Bug 修复与冒烟测试对齐
- 修复 `WXPointsStore` 中 `addDelta:` / `reverseRecord:` / `updateShipping:` / `setAlias:` 在后台线程回调主线程可能导致的 AB-BA 死锁隐患。
- 修复 `WXPointsStore applyCloudEvents:` 浅拷贝导致落盘失败无法回滚的问题（改深拷贝并加 nil 防护）。
- 修复合并客户遗漏 `memberLinkToken`、待发认领码与运费补贴账户的问题（新增 `WXFreightStore mergeCustomer:intoCustomer:`），恢复出厂同步清理运费配置与缓存通知。
- 修复 `Tweak.m` 输入运费指令停顿 0.9 秒抢弹并提前清空输入框的误触问题，补齐运费指令执行后自动回填通知草稿闭环，`WXAddressPasteBanner` 改用 Auto Layout。
- 修复 `WXAppLock` 密保验证失败缺少「取消」按钮、写盘失败未回滚的问题。
- 对齐 `tools/MemberCenterSmoke.m` 断言：验证输入 `#运费补贴50` 停顿不误弹不清空、发送拦截正常弹窗，并补齐批量扣除、同日防重复、运费合并与「净采购 > 0」当月已开单口径回归断言。

## 二、本次完整修改文件清单（共 17 个文件）

1. `WeChatPointsTweak/WXMemberUI.h`
2. `WeChatPointsTweak/WXMemberUI.m`
3. `WeChatPointsTweak/WXPointsStore.h`
4. `WeChatPointsTweak/WXPointsStore.m`
5. `WeChatPointsTweak/WXFreightStore.h`
6. `WeChatPointsTweak/WXFreightStore.m`
7. `WeChatPointsTweak/WXFreightFormVC.h`
8. `WeChatPointsTweak/WXFreightFormVC.m`
9. `WeChatPointsTweak/WXAppLock.h`
10. `WeChatPointsTweak/WXAppLock.m`
11. `WeChatPointsTweak/WXMemberWorkbenchVC.m`
12. `WeChatPointsTweak/WXMemberCustomerVC.m`
13. `WeChatPointsTweak/WXSettingsVC.m`
14. `WeChatPointsTweak/Tweak.m`
15. `Repurchase/WXRepurchaseBall.m`
16. `tools/MemberCenterSmoke.m`
17. `UPGRADE_NOTES.md`
