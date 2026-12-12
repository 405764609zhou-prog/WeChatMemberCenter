# 微信会员插件 UI / 打开逻辑 / 功能升级说明（v0.21.4 R4 完整版）

## 一、R4 新增升级（在完整保留 R1 / R2 / R3 全部改动基础上叠加）

### 1. 长按悬浮球菜单精简与透明 Liquid Glass 重构（`Repurchase/WXRepurchaseBall.m`）
- **砍掉冗余入口**：移除与「复购管家 / 常用设置」重复的「复购设置与 AI 配置」行，精简为 4 项清晰高频动作。
- **全新透明毛玻璃浮层 UI**：
  - 24pt 大圆角 `WXUILiquidGlassView` 主壳 + 顶部实时状态头（翡翠绿点 + `快捷入口` + 右侧动态胶囊 `待跟进 X 人` / `今日已清零`）。
  - 中部半透明内嵌玻璃卡片承载 2 个核心大入口：`会员工作台`（绿 Squircle 图标 + 副标题）与 `复购管家`（琥珀 Squircle 图标 + 副标题 + 实时红色数字角标）。
  - 底部改为并排双毛玻璃胶囊控制键：`贴边收起 / 展开球体` 与 `隐藏悬浮球`，视觉紧凑利落，彻底告别丑陋的旧版长条菜单。

### 2. 会员工作台核心卡：本月目标进度条 + 较上月环比（`WeChatPointsTweak/WXMemberWorkbenchVC.m`）
- 不额外堆大图表、不拉长首页，直接嵌在工作台顶部「本月」数据卡页脚：
  - **较上月环比胶囊**：自动对比上月净采购米数（`较上月 +X.X%` / `较上月 -X.X%`）。
  - **月采购目标 + 月运费预算双进度条**：点按右侧「设目标 / 调目标」可随时设定或清零目标值（分别存储，填 0 自动隐藏），采购进度条翡翠绿、运费预算随使用率自动呈蓝 / 琥珀（≥85%）/ 红（≥100%）预警。
  - 监听运费变更通知，发放批量运费后预算进度条即时刷新。

### 3. 复购管家去重 & 复购设置全面重设计（`Repurchase/WXRepurchaseEngine.h/.m`、`Repurchase/WXRepurchaseVC.m`、`WeChatPointsTweak/WXSettingsHubVC.h/.m`）
- **砍掉复购管家冗余入口**：移除复购管家右上角多余的「会员工作台」图标，仅保留设置齿轮。
- **复购复盘升级为「本月 / 上月 / 累计」**：解决「本月」与「近 30 天」到下旬几乎重合的问题；重做复盘卡视觉为通透白卡 + `0.5pt` 十字细分割线 + 4 色微图标。
- **复购设置首页升级为「实时状态看板菜单」**：`WXSettingsHubVC` 新增 `detailProvider` 与 `onWillAppear` 实时刷新机制，首页 5 项直接展示当前生效状态（跟进参数摘要、话术总条数、当前 AI 人设与本月活动、**独立拎到首页的「免打扰名单」实时静音人数**、悬浮球与缩边状态），并修正残留的旧版悬浮球手势文案。
- **跟进规则二级页重构**：将 11 行单调长列表拆为 **「核心提醒时机」「新客与沉睡判定」「防骚扰与换礼」** 3 个分组，改用苹果原生左右对齐键值排版（右侧翡翠绿等宽当前值）。

---

## 二、R1 + R2 + R3 已保留的全部核心能力（零回滚）
- 微信翡翠绿 `#07C160` + 苹果原生 `#F2F2F7`/`#FFFFFF` 视觉系统与整行字号联动 Bento 卡片。
- 悬浮球 0ms 响应、收起态一步直达、防双层叠弹、单聊透明 Liquid Glass 毛玻璃浮层抽屉（含键盘避让与完成工具条）。
- 完整「批量发放 / 扣除运费补贴」：五选一对象筛选、全插件统一「本月采购 − 退货 > 0」开单口径、带本月采购/退货米数的预览名单、同日防重复警告与严格密码二次确认。
- 手机端排行榜真实姓名展示（点击进客户详情），导出 CSV 兼容网页后台脱敏口径。
- 工作台与常用设置彻底去重、客户详情 4 大板块 7 套定制 Cell 重做、客户详情右上角 `···` 彻底去重、客户通知 4 项开关默认关闭（schema 8 一次性迁移）。
- 底层深度 Bug 修复与冒烟测试全量对齐。

## 三、相对原上传包的完整改动文件清单（共 22 个文件）

1. `WeChatPointsTweak/WXConfig.h`
2. `WeChatPointsTweak/WXSettings.m`
3. `WeChatPointsTweak/WXMemberUI.h`
4. `WeChatPointsTweak/WXMemberUI.m`
5. `WeChatPointsTweak/WXPointsStore.h`
6. `WeChatPointsTweak/WXPointsStore.m`
7. `WeChatPointsTweak/WXFreightStore.h`
8. `WeChatPointsTweak/WXFreightStore.m`
9. `WeChatPointsTweak/WXFreightFormVC.h`
10. `WeChatPointsTweak/WXFreightFormVC.m`
11. `WeChatPointsTweak/WXAppLock.h`
12. `WeChatPointsTweak/WXAppLock.m`
13. `WeChatPointsTweak/WXMemberWorkbenchVC.m`
14. `WeChatPointsTweak/WXMemberCustomerVC.m`
15. `WeChatPointsTweak/WXSettingsHubVC.h`
16. `WeChatPointsTweak/WXSettingsHubVC.m`
17. `WeChatPointsTweak/WXSettingsVC.m`
18. `WeChatPointsTweak/Tweak.m`
19. `Repurchase/WXRepurchaseEngine.h`
20. `Repurchase/WXRepurchaseEngine.m`
21. `Repurchase/WXRepurchaseBall.m`
22. `Repurchase/WXRepurchaseVC.m`
23. `tools/MemberCenterSmoke.m`
24. `UPGRADE_NOTES.md`
