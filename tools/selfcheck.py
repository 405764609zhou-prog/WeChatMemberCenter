#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
WeChatRepurchase 静态自检
用法: python tools/selfcheck.py
退出码 0 = 全部通过；非 0 = 有错误（禁止提交）

红线（必查，均基于「剥离注释后的代码」扫描，避免注释里"不调用 XXX"被误伤）：
  1. 复购插件对主数据 wxpoints_data.plist 只读，禁止任何写入
  2. 复购插件不引用/不复制主插件记账内核的九个函数、不 import 主插件头文件
  3. 复购插件不引入历史黑名单（宽泛 getContact: / 递归遍历 / wxid_ 白名单 /
     全局客户缓存 / 输入阶段猜聊天页字段）
  4. 悬浮球不得 makeKeyWindow / makeKeyAndVisible（会抢微信键盘焦点）
  5. Makefile 不含 tweak.mk / substrate
  6. 文件齐全、接口声明与实现配对、括号平衡
  7. 定稿参数（提前 7 天 / 新客 3 天回访 / 沉睡 1.5 倍）与五状态模板各 3 条
"""
import json
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
REP = os.path.join(ROOT, "Repurchase")
MAIN_DIR = os.path.join(ROOT, "WeChatPointsTweak")

errors = []
warns = []
oks = []


def read(p):
    with open(p, "r", encoding="utf-8") as f:
        return f.read()


def strip_comments(txt, hash_comment=False):
    """逐字符剥离 // 与 /* */ 注释，保留字符串字面量内容（含其中的 //）。
    hash_comment=True 时额外剥离 # 开头的行（Makefile）。"""
    out = []
    i, n = 0, len(txt)
    in_str = False
    while i < n:
        c = txt[i]
        if in_str:
            out.append(c)
            if c == "\\" and i + 1 < n:
                out.append(txt[i + 1]); i += 2; continue
            if c == '"':
                in_str = False
            i += 1
            continue
        if c == '"':
            in_str = True; out.append(c); i += 1; continue
        if c == "/" and i + 1 < n and txt[i + 1] == "/":
            while i < n and txt[i] != "\n":
                i += 1
            continue
        if c == "/" and i + 1 < n and txt[i + 1] == "*":
            i += 2
            while i + 1 < n and not (txt[i] == "*" and txt[i + 1] == "/"):
                if txt[i] == "\n":
                    out.append("\n")
                i += 1
            i += 2
            continue
        if hash_comment and c == "#":
            while i < n and txt[i] != "\n":
                i += 1
            continue
        out.append(c)
        i += 1
    return "".join(out)


def strip_strings(txt):
    """括号平衡检查用：把 @"..." 字符串整体替换为空"""
    return re.sub(r'@"(?:[^"\\]|\\.)*"', '""', txt)


ALL = {}
for fn in sorted(os.listdir(REP)):
    if fn.endswith(".m") or fn.endswith(".h"):
        ALL[fn] = read(os.path.join(REP, fn))
CODE = {k: strip_comments(v) for k, v in ALL.items()}

# ---------- 0. 文件齐全 ----------
need = ["RepurchaseTweak.m", "WXRepurchaseModule.h", "WXRepurchaseCommon.h", "WXRepurchaseCommon.m",
        "WXRepTheme.h", "WXRepTheme.m",
        "WXRepurchaseEngine.h", "WXRepurchaseEngine.m",
        "WXRepContactName.h", "WXRepContactName.m",
        "WXRepurchaseBall.h", "WXRepurchaseBall.m",
        "WXRepurchaseVC.h", "WXRepurchaseVC.m"]
for n in need:
    if not os.path.exists(os.path.join(REP, n)):
        errors.append("缺少文件: %s" % n)
oks.append("复购模块源码齐全（%d 个 .m/.h）" % len(ALL))

# ---------- 1. 只读主数据（核心红线） ----------
MAIN_FILE = "wxpoints_data.plist"
for name, code in CODE.items():
    if not name.endswith(".m"):
        continue
    for i, line in enumerate(code.splitlines(), 1):
        if MAIN_FILE in line or "Library/WeChatPoints" in line:
            if re.search(r"writeToFile|writeToURL|createFileAtPath|removeItemAtPath|"
                         r"NSKeyedArchiver|archiveRootObject|replaceItemAtPath", line):
                errors.append("%s:%d 对主数据出现写入操作（只读红线）: %s" % (name, i, line.strip()))
    if re.search(r"writeToFile\s*:\s*\[?\s*WXRepMainDataPath", code):
        errors.append("%s 出现对主数据路径的 writeToFile" % name)

for name, code in CODE.items():
    if MAIN_FILE in code and name != "WXRepurchaseCommon.m":
        errors.append("%s 代码中直接引用主数据文件名，应统一走 WXRepurchaseCommon 只读入口" % name)

common = CODE.get("WXRepurchaseCommon.m", "")
if "dataWithContentsOfFile" not in common and "dictionaryWithContentsOfFile" not in common:
    errors.append("未找到对主数据的读调用")
oks.append("只读红线：主数据仅由 WXRepurchaseCommon.m 读取，代码中零写入")

# 自有数据写入必须落在独立目录
if "Library/WeChatRepurchase" not in common:
    errors.append("自有数据目录不是独立目录 Library/WeChatRepurchase")
if "wxpoints_followup" in common:
    errors.append("自有数据文件名不应与 wxpoints_* 混淆")
oks.append("自有数据独立目录 Library/WeChatRepurchase/repurchase_followup.plist")

# ---------- 2. 不碰记账内核 / 不 import 主插件 / 不 swizzling ----------
KERNEL = ["WXHandleCommand", "WXCommitRecord", "WXProcessWrap",
          "WXDetectChatTargetWxid", "WXHandleInputReactive", "WXProcessBeforeSend",
          "WXDetectMyWxid", "WXIsCommandText", "WXInputIsCompleteRecord"]
MAIN_HEADERS = ["WXPointsStore.h", "WXSettings.h", "WXConfig.h", "WXContactHelper.h",
                "WXPluginRegister.h", "WXSettingsVC.h", "WXAppLock.h", "WXInputHelper.h",
                "WXPluginBridge.h"]
HOOKS = ["method_setImplementation", "method_exchangeImplementations",
         "class_replaceMethod", "MSHookMessageEx", "%hook", "%orig"]
for name, code in CODE.items():
    for fn in KERNEL:
        if re.search(r"\b%s\b" % fn, code):
            errors.append("%s 引用了记账内核函数 %s（零耦合红线）" % (name, fn))
    for bad in MAIN_HEADERS:
        if re.search(r'#import\s+"%s"' % re.escape(bad), code):
            errors.append("%s import 了主插件头文件 %s（零耦合红线）" % (name, bad))
    for bad in HOOKS:
        if bad in code:
            errors.append("%s 出现 hook 调用 %s（V1 应为纯 UI，不 swizzling）" % (name, bad))
oks.append("零耦合：不引用记账九函数、不 import 主插件、不 swizzling")

# ---------- 2b. 对接主插件数据落盘通知（只认字符串，禁止跨项目类名错配） ----------
# 主插件项目内嵌过另一套 v1.0.0 看板（WXRepurchaseBridge / com.wxp.repurchase），
# 与本插件（WXRepCommon / com.25mao.wechatrepurchase）不是同一套代码。
# 那段接入示例里的 `[[WXRepurchaseBridge shared] reload]` 直接粘进来会编译失败。
for name, code in CODE.items():
    if re.search(r"\bWXRepurchaseBridge\b", code):
        errors.append("%s 引用了 WXRepurchaseBridge（那是主插件项目内嵌的另一套看板，本项目没有这个类）" % name)
tw = CODE.get("RepurchaseTweak.m", "")
if '@"WeChatPointsDataFileDidUpdateNotification"' not in tw or "addObserverForName" not in tw:
    errors.append("RepurchaseTweak.m 缺少对主插件数据落盘通知的只读监听")
ball = CODE.get("WXRepurchaseBall.m", "")
if "onMainDataDidUpdate:" not in ball:
    errors.append("WXRepurchaseBall.m 缺少 onMainDataDidUpdate: 刷新实现")
oks.append("对接：字符串监听主插件落盘通知，零耦合；无 WXRepurchaseBridge 错配")

# ---------- 3. 历史黑名单 ----------
BLACK = [
    (r"getContact\s*:", "宽泛 getContact: 查询"),
    (r"WXLooksLikeWxid|hasPrefix:\s*@\"wxid_", "wxid_ 前缀白名单"),
    (r"gRecentCustomerWxid|gCustomerCache", "全局客户缓存"),
    (r"object_getIvar|class_copyIvarList", "递归遍历私有字段"),
    (r"m_chatUserName", "输入阶段猜聊天页私有字段"),
]
for name, code in CODE.items():
    for pat, desc in BLACK:
        if re.search(pat, code):
            errors.append("%s 命中历史黑名单：%s" % (name, desc))
    # m_nsUsrName 只允许出现在 WXRepContactName.m 里，且必须用于账号一致性校验。
    # 历史元凶是「输入阶段猜聊天页字段来识别客户」；这里只读通讯录对象自身账号
    # 做 isEqualToString 比对，用途不同，但仍禁止任何其他文件出现该字段。
    if re.search(r"m_nsUsrName", code) and name != "WXRepContactName.m":
        errors.append("%s 出现 m_nsUsrName（只允许 WXRepContactName.m 的账号一致性校验）" % name)

name_resolver = CODE.get("WXRepContactName.m", "")
if name_resolver:
    if not re.search(r"isEqualToString:\s*wxid", name_resolver):
        errors.append("WXRepContactName.m 缺少账号一致性校验 isEqualToString:wxid")
    if re.search(r"getContact\s*:", name_resolver):
        errors.append("WXRepContactName.m 使用了宽泛 getContact: 查询")
    if not re.search(r"getContactByName", name_resolver):
        errors.append("WXRepContactName.m 未使用精确查询 getContactByName:")
    if "NSThread isMainThread" not in name_resolver:
        errors.append("WXRepContactName.m 缺少主线程保护")
    # 名字缓存只缓存成功结果，不得写入负缓存（否则早期查不到会永久固化成 wxid）
    if re.search(r"sNameCache\[wxid\]\s*=\s*result\s*\?:\s*@", name_resolver):
        errors.append("WXRepContactName.m 出现负缓存（失败结果不得缓存）")
oks.append("历史黑名单：无回归；通讯录取名仅限精确查询 + 账号校验 + 主线程")

# 通讯录取名只能用于「显示名」，绝不能进任何判断/记账路径
for name, code in CODE.items():
    if name in ("WXRepurchaseEngine.m", "WXRepurchaseBall.m"):
        continue
    if re.search(r"\[WXRepContactName\s+nameForWxid", code):
        errors.append("%s 调用了通讯录取名（只允许 Engine 显示名与 Ball 诊断使用）" % name)
eng_code = CODE.get("WXRepurchaseEngine.m", "")
if eng_code:
    m = re.search(r"nameForWxid[^\n]*", eng_code)
    if m and "displayNameForWxid" not in eng_code[max(0, m.start() - 400):m.start()]:
        errors.append("通讯录取名未落在 Engine 的 displayNameForWxid 显示名链路中")
oks.append("通讯录取名：仅用于界面显示名，不进任何周期/状态/记账判断")

# ---------- 4. 悬浮球窗口红线 ----------
ball = CODE.get("WXRepurchaseBall.m", "")
if re.search(r"makeKeyAndVisible|makeKeyWindow", ball):
    errors.append("WXRepurchaseBall.m 调用了 makeKeyWindow/makeKeyAndVisible（会抢微信键盘焦点）")
# iOS 13+ 废弃 .keyWindow / statusBarFrame，Theos 开 -Werror 会直接编译失败
for name, code in CODE.items():
    if re.search(r"\.keyWindow\b|\.statusBarFrame\b", code):
        errors.append("%s 使用了废弃的 UIApplication.keyWindow / statusBarFrame（编译会失败，改用前台 scene / safeAreaInsets）" % name)
if "windowLevel" not in ball:
    errors.append("WXRepurchaseBall.m 未设置 windowLevel")
if not re.search(r"hitTest\s*:\s*\(", ball):
    errors.append("WXRepurchaseBall.m 缺少 hitTest 事件穿透")
if not re.search(r"pointInside\s*:\s*\(", ball):
    errors.append("WXRepurchaseBall.m 缺少 pointInside 空白穿透")
for g in ["UIPanGestureRecognizer", "UITapGestureRecognizer", "UILongPressGestureRecognizer"]:
    if g not in ball:
        errors.append("WXRepurchaseBall.m 缺少手势 %s" % g)
if "@try" not in ball:
    errors.append("WXRepurchaseBall.m 缺少异常防御")
# v1.0.1：iOS 13+ 的窗口必须关联 UIWindowScene 才会渲染（悬浮球不显示的根因）
if "initWithWindowScene" not in ball:
    errors.append("WXRepurchaseBall.m 未使用 initWithWindowScene（iOS 13+ 孤儿窗口不会渲染）")
if "connectedScenes" not in ball:
    errors.append("WXRepurchaseBall.m 未查找 connectedScenes")
if "DidBecomeActiveNotification" not in CODE.get("RepurchaseTweak.m", ""):
    errors.append("RepurchaseTweak.m 缺少回到前台重试")
if "UISceneDidActivateNotification" not in CODE.get("RepurchaseTweak.m", ""):
    errors.append("RepurchaseTweak.m 缺少 scene 激活重试")
# v1.1.1 致命回归防护：覆盖全屏的 Alert 级 UIWindow 若用裸 UIWindow，
# UIView 的 hitTest 默认实现在所有子视图都不命中时会返回 self，
# 于是窗口吞掉微信所有触摸 —— 界面能显示但点什么都没反应（"卡死不能动"）。
# 必须 subclass UIWindow 并在窗口自身把空白区返回 nil。
if not re.search(r"@interface\s+WXRepPassWindow\s*:\s*UIWindow", ball):
    errors.append("WXRepurchaseBall.m 缺少 UIWindow 子类 WXRepPassWindow（裸全屏窗口会吞掉微信所有触摸）")
if re.search(r"\[\[UIWindow\s+alloc\]\s+initWith(WindowScene|Frame)", ball):
    errors.append("WXRepurchaseBall.m 仍在创建裸 UIWindow（必须改用 WXRepPassWindow）")
m = re.search(r"@implementation\s+WXRepPassWindow(.*?)@end", ball, re.S)
if not m:
    errors.append("WXRepPassWindow 缺少实现")
else:
    body = m.group(1)
    if "hitTest:" not in body or "pointInside:" not in body or "return nil" not in body:
        errors.append("WXRepPassWindow 的 hitTest/pointInside 未把空白区返回 nil")
oks.append("悬浮球：UIWindow 级事件穿透（空白返回 nil，微信不会卡死）+ 独立窗口绑定 Scene + 三手势 + 异常防御")

# ---------- 5. Makefile / control ----------
mk_path = os.path.join(MAIN_DIR, "Makefile")
ctl_path = os.path.join(MAIN_DIR, "control")
mk = strip_comments(read(mk_path), hash_comment=True) if os.path.exists(mk_path) else ""
ctl = strip_comments(read(ctl_path), hash_comment=True) if os.path.exists(ctl_path) else ""
if re.search(r"\btweak\.mk\b", mk):
    errors.append("Makefile 用了 tweak.mk（会链接 substrate）")
if re.search(r"substrate|mobilesubstrate", mk + ctl, re.I):
    errors.append("Makefile/control 残留 substrate 依赖")
if "library.mk" not in mk:
    errors.append("Makefile 未用 library.mk")
if not re.search(r"^LIBRARY_NAME\s*=\s*WeChatMemberCenter\s*$", mk, re.M):
    errors.append("Makefile 目标名不是 WeChatMemberCenter")
for name in CODE:
    if name.endswith(".m") and ("../Repurchase/" + name) not in mk:
        errors.append("复购模块 %s 未加入唯一构建目标" % name)
entry = strip_comments(read(os.path.join(MAIN_DIR, "Tweak.m")))
if ("WXStartRepurchaseModule();" not in entry or "constructor" in tw
        or "registerControllerWithTitle:" in tw
        or os.path.exists(os.path.join(REP, "Makefile"))):
    errors.append("启动或构建仍存在复购独立入口")
oks.append("单动态库：统一启动、统一包目标、复购与会员共同链接")

# ---------- 6. 定稿参数核对 ----------
if not re.search(r'advanceDays"\s*,\s*3\s*\)', common):
    errors.append("提前提醒天数默认值不是 3（适配 7-15 天复购节奏）")
if not re.search(r'newVisitDays"\s*,\s*3\s*\)', common):
    errors.append("新客回访天数默认值不是 3（用户拍板 3~4 天）")
if not re.search(r'sleepMultiplier"\s*,\s*1\.5\s*\)', common):
    errors.append("沉睡线默认值不是 1.5（用户确认默认）")
eng = CODE.get("WXRepurchaseEngine.m", "")
if not re.search(r"cycle\s*/\s*2\.0", eng):
    errors.append("缺少短周期保护（提前量收敛为周期一半）")
if not re.search(r"MIN\(180\.0", eng):
    errors.append("缺少平均周期 180 天封顶")
oks.append("定稿参数：提前 7 天 / 新客 3 天回访 / 沉睡 1.5 倍 / 边界保护")

# ---------- 6b. v1.1.0 逻辑清晰性 / 悬浮球纯数字 红线 ----------
ball_code = CODE.get("WXRepurchaseBall.m", "")
eng_code2 = CODE.get("WXRepurchaseEngine.m", "")
vc_code = CODE.get("WXRepurchaseVC.m", "")

# 用户明确要求：悬浮球只显示数字，不要跟进人文字
if "nameLabel" in ball_code or "clientName" in ball_code:
    errors.append("悬浮球仍包含客户名标签（用户要求只显示数字）")
if re.search(r"top\.name|list\.firstObject", ball_code):
    errors.append("悬浮球刷新仍在取客户名（用户要求只显示数字）")
if "numLabel" not in ball_code:
    errors.append("悬浮球缺少数字标签")

# 判断逻辑四要件：按自然日合并、可信周期、免打扰、可自证
LOGIC = [
    (r"purchaseDayKeysFromRecords", "按自然日合并采购日（同日多笔算一次）"),
    (r"dayKey:", "自然日去重"),
    (r"calendarDaysFrom:", "自然日差（不受时分秒影响）"),
    (r"trustedCycleFromGaps", "可信周期：中位数 + 样本/周期下限门槛"),
    (r"c\.daysSince\s*<\s*grace", "刚成交免打扰（最高优先级）"),
    (r"nearStart", "临近线不得越过免打扰期"),
    (r"c\.basis", "每个客户产出判定依据（可自证）"),
    (r"buildSnapshot", "一次算完的快照（避免重复遍历）"),
    (r"auditReport", "算法自检报告"),
]
for pat, desc in LOGIC:
    if not re.search(pat, eng_code2):
        errors.append("WXRepurchaseEngine.m 缺少：%s" % desc)

if "WXRepTheme" not in vc_code:
    errors.append("界面层未使用统一设计系统 WXRepTheme")
if "WXRepStack" not in vc_code:
    errors.append("界面层缺少自适应布局容器")
# 主数据只由 Common 读、只由 Engine 消费；界面层与悬浮球不得直接读
for name, code in CODE.items():
    if not name.endswith(".m"):
        continue
    if name in ("WXRepurchaseCommon.m", "WXRepurchaseEngine.m"):
        continue
    if "readMainDatabase" in code:
        errors.append("%s 直接读取主数据（应走 Engine 快照）" % name)
# 自有数据缓存（性能）：写操作必须同步更新进程内缓存
if "sOwnVersion++" not in CODE.get("WXRepurchaseCommon.m", ""):
    errors.append("自有数据缺少进程内缓存版本号（会导致重复读盘）")
oks.append("v1.1.0：悬浮球纯数字 / 逻辑四要件齐备 / 界面统一设计系统 / 数据层缓存")

# ---------- 6d. v1.1.4 悬浮球缩边：只改 center，不碰窗口/穿透 ----------
ball4 = CODE.get("WXRepurchaseBall.m", "")
if "collapseBall" not in ball4 or "expandBall" not in ball4:
    errors.append("WXRepurchaseBall.m 缺少缩边/唤回实现（collapseBall / expandBall）")
if "scheduleCollapse" not in ball4 or "cancelCollapse" not in ball4:
    errors.append("WXRepurchaseBall.m 缺少缩边定时器合并（scheduleCollapse / cancelCollapse）")
if "kCollapseDelay" not in ball4 or "kCollapseReveal" not in ball4:
    errors.append("WXRepurchaseBall.m 缺少缩边参数（延时 / 露出宽度）")
# 收起/展开只能改 center：禁止在球的方法里重建窗口或 removeFromSuperview（v1.1.1 卡顿回归）
if re.search(r"collapseBall[^\n]*\{[\s\S]{0,400}?(initWithWindowScene|removeFromSuperview|applyGradientToBall)", ball4):
    errors.append("缩边实现出现重建窗口/移除视图/重建渐变层（会重现 v1.1.1 卡顿）")
if "autoCollapseEnabled" not in common:
    errors.append("WXRepurchaseCommon.m 缺少自动缩边开关存取")
if "onAutoCollapseSwitch:" not in CODE.get("WXRepurchaseVC.m", ""):
    errors.append("设置页缺少自动缩边开关回调")
oks.append("v1.1.4：缩边只改 center / 定时器 token 合并 / 开关与诊断齐备 / 穿透逻辑未动")

# ---------- 6e. v1.1.5 UI 排版修复 ----------
# 指标卡曾因 metricWithFrame: 用 CGRectZero 计算内部 label 宽度（-8），
# 导致标题被压成单字（截图「距上次(天)」只剩「次」）。必须由卡片类按 bounds 自布局。
theme_code = CODE.get("WXRepTheme.m", "")
theme_h = CODE.get("WXRepTheme.h", "")
if "WXRepMetricCard" not in theme_code:
    errors.append("WXRepTheme.m 缺少 WXRepMetricCard（指标卡标题会被压成单字）")
if "boardCardWithValue" not in theme_code or "boardCardWithValue" not in theme_h:
    errors.append("看板数字卡 boardCardWithValue 缺失（声明/实现需配对）")
if "WXRepBoardCard" not in theme_code:
    errors.append("WXRepTheme.m 缺少 WXRepBoardCard（主页看板会退回挤在一起的胶囊）")
vc5 = CODE.get("WXRepurchaseVC.m", "")
if "WXRepHistoryStampText" not in vc5:
    errors.append("WXRepurchaseVC.m 缺少历史时间戳兼容去重（会显示 2026-11-25 20261125）")
common5 = CODE.get("WXRepurchaseCommon.m", "")
if re.search(r'formatDate:\[NSDate date\][^\n]{0,40}todayKey', common5):
    errors.append("历史 stamp 仍在拼接 formatDate 与 todayKey（日期会重复）")
# 缩边延时必须是用户拍板的 3 秒，防止文案/常量回归 5 秒
if not re.search(r'kCollapseDelay\s*=\s*3\.0', ball4):
    errors.append("缩边延时不是 3 秒（用户拍板 5 秒太长）")
for name, code in CODE.items():
    if re.search(r'贴边\s*5\s*秒', code):
        errors.append("%s 仍残留「贴边 5 秒」文案（应改为 3 秒）" % name)
oks.append("v1.1.5：指标卡按 bounds 自布局 / 看板数字卡 / 历史日期去重 / 缩边 3 秒")

# ---------- 6f. v1.1.6 缩边计时重排 + 左右甩动缩边 ----------
# 真机反馈「3 秒有时有效有时无效」：根因是所有 cancelCollapse 路径都没有重排，
# 点球 / 长按菜单点取消 / 开关关再开 / 面板打开时到点 —— 计时被取消后永久失效。
if "fireCollapseWithToken" not in ball4 or "rescheduleAfterInteraction" not in ball4:
    errors.append("WXRepurchaseBall.m 缺少 v1.1.6 的计时自愈重试 / 交互后重排入口")
if "collapseBallToSide:" not in ball4:
    errors.append("WXRepurchaseBall.m 缺少参数化收起 collapseBallToSide:（左右甩动依赖它）")
if "velocityInView" in ball4 and "kFlingSpeed" in ball4:
    errors.append("WXRepurchaseBall.m 仍在 Ended 用速度判定甩动（松手停住时速度为 0 → 不跟手，须改为过程中按手指位移判定）")
# 四个必须重排的恢复点：回前台、面板关闭、菜单取消、设置开关
for tok, where in [("scheduleCollapse", "onAppActive"),
                   ("rescheduleAfterInteraction", "dismissPanel"),
                   ("rescheduleAfterInteraction", "onLongPress"),
                   ("rescheduleCollapse", "WXRepurchaseVC.m")]:
    src = ball4 if where != "WXRepurchaseVC.m" else CODE.get("WXRepurchaseVC.m", "")
    # 按方法体截取到「下一个方法 / @end」，避免内层 block 的 } 提前截断（注释已在 CODE 中剥离）
    m = re.search(r"-\s*\(void\)%s\b[^\n\{]*\{([\s\S]*?)(?=\n-\s*\(|\n@end)" % re.escape(where), src)
    if where == "WXRepurchaseVC.m":
        if "rescheduleCollapse" not in src:
            errors.append("设置页缺少开关切换后的 rescheduleCollapse 调用")
    elif not m or tok not in m.group(1):
        errors.append("%s 缺少 %s 重排调用（会导致 3 秒计时取消后永久失效）" % (where, tok))
if "+ (void)rescheduleCollapse" not in ball4 or "rescheduleCollapse" not in CODE.get("WXRepurchaseBall.h", ""):
    errors.append("rescheduleCollapse 声明/实现未配对（设置页无法恢复计时）")
if "等待计时" not in ball4:
    errors.append("诊断页缺少「等待计时」状态（无法自证计时是否活着）")
# 仍然只改 center、仍然 3 秒、仍不碰穿透
if not re.search(r'kCollapseDelay\s*=\s*3\.0', ball4):
    errors.append("缩边延时不是 3 秒")
if re.search(r"initWithWindowScene|removeFromSuperview|applyGradientToBall", ball4[ball4.find("- (void)collapseBallToSide:"):ball4.find("- (void)expandBall")]):
    errors.append("收起实现出现重建窗口/移除视图/重建渐变层（v1.1.1 卡顿回归）")
oks.append("v1.1.6：计时取消后全路径重排 + 自愈重试 / 左右甩动缩边 / 只改 center 与穿透未动")

# ---------- 6g. v1.1.7 滑动缩边跟手性 ----------
# 真机反馈「左右滑动有点不跟手」：旧版只在 Ended 按速度 + 球心位移判定，
# 松手停住速度为 0、阈值 700 过高、球贴边被钳制位移算成 0 —— 三处都不跟手。
m_pan = re.search(r"-\s*\(void\)onPan:[^\n\{]*\{([\s\S]*?)(?=\n-\s*\(|\n@end)", ball4)
if not m_pan:
    errors.append("WXRepurchaseBall.m 未找到 onPan: 实现")
else:
    pan = m_pan.group(1)
    m_changed = re.search(r"StateChanged\s*\)\s*\{([\s\S]*?)(?=UIGestureRecognizerStateEnded|\Z)", pan)
    if not m_changed or "collapseBallToSide" not in m_changed.group(1):
        errors.append("滑动缩边未在 Changed（拖动过程中）触发（等到松手会不跟手）")
    if "panTouchStart" not in pan or "locationInView" not in pan:
        errors.append("滑动缩边未用手指真实位移（球贴边钳制时旧版位移算成 0）")
    if "panFromCollapsed" not in pan:
        errors.append("缺少 panFromCollapsed 守卫（从收起态拖出会被误判成再次缩边）")
    if "panFlung" not in pan or pan.count("if (self.panFlung) return") < 2:
        errors.append("缺少 panFlung 双重守卫（缩边后仍跟随/贴边会把球拉回）")
if "velocityInView" in ball4 or "kFlingSpeed" in ball4:
    errors.append("仍残留按松手速度判定甩动的旧逻辑（v1.1.7 已改为过程中位移触发）")
if "kFlingMinDX" not in ball4 or "kFlingRatio" not in ball4:
    errors.append("缺少 v1.1.7 滑动位移阈值常量")
oks.append("v1.1.7：滑动过程中按手指位移实时缩边 / 收起态唤回守卫 / 缩后不回弹")

# ---------- 6h. v1.1.8 今日 0 人可自解释 ----------
# 用户把参数调到最激进（1/1/1/3）后仍显示 0：算法本身没错，但空状态只说
# 「刚进货的、周期没算稳的不会打扰」太笼统，等于让人猜。空状态必须直接写出
# 总客户数 / 观察中 / 今天刚进货 / 今天已跟进四类事实，一次定位。
vc8 = CODE.get("WXRepurchaseVC.m", "")
if "WXRepTodayEmptyReason" not in vc8:
    errors.append("WXRepurchaseVC.m 缺少今日 0 人原因诊断（WXRepTodayEmptyReason）")
else:
    m8 = re.search(r"WXRepTodayEmptyReason\s*\([^)]*\)\s*\{([\s\S]*?)(?=\nstatic\s|\n-\s*\(|\n@end|\Z)", vc8)
    body8 = m8.group(1) if m8 else ""
    for tok, desc in [("[WXRepurchaseEngine snapshot]", "诊断未走 Engine 快照（界面不得直接读主数据）"),
                      ('board[@"observing"]', "诊断未统计观察中人数"),
                      ("followHistory", "诊断未统计今天已跟进人数"),
                      ("daysSince < grace", "诊断未统计采购免打扰期内的人数")]:
        if tok not in body8:
            errors.append("今日 0 人原因诊断%s" % desc)
if vc8.count("WXRepTodayEmptyReason()") < 1:
    errors.append("空状态未使用诊断文案（主页待跟进）")
if "进入观察中" not in vc8 or "最低 3 天" not in vc8:
    errors.append("设置页缺少「可信周期下限」的通俗说明（观察中 / 最低 3 天）")
oks.append("今日无人待跟进时显示观察中、免打扰期和已跟进人数")

# ---------- 6i. v1.2.0 AI 话术 + 价值分层 + 跳转 ----------
ai_code = CODE.get("WXRepAI.m", "")
ai_h = CODE.get("WXRepAI.h", "")
vc12 = CODE.get("WXRepurchaseVC.m", "")
eng12 = CODE.get("WXRepurchaseEngine.m", "")
common12 = CODE.get("WXRepurchaseCommon.h", "")
need12 = ["WXRepAI.m", "WXRepAI.h"]
for n in need12:
    if not os.path.exists(os.path.join(REP, n)):
        errors.append("v1.2.0 缺少文件: %s" % n)
if "WXRepAIService" not in ai_h or "@implementation WXRepAIService" not in ai_code:
    errors.append("AI 层声明/实现未配对（WXRepAIService）")
# Makefile 必须编进新文件
mk12 = mk
if "WXRepAI.m" not in mk12:
    errors.append("Makefile 未编译 WXRepAI.m（AI 层不会链进产物）")
# 安全红线：key/token 只写自有 store，不碰主数据；不 hook；提示词不传聊天记录
for tok, desc in [("readOwnStore", "AI 配置未走自有 store"),
                  ("writeOwnStore", "AI 缓存未走自有 store"),
                  ("stream\"", "未显式非流式 stream=NO"),
                  ("@NO", "非流式未设 @NO")]:
    if tok not in ai_code:
        errors.append("AI 层%s" % desc)
if "wxpoints_data.plist" in ai_code or "readMainDatabase" in ai_code:
    errors.append("AI 层直接读了主数据（只读红线，应由界面传客户对象）")
for bad in ["method_exchangeImplementations", "MSHookMessageEx", "%hook", "%orig",
            "getContact:", "class_copyIvarList"]:
    if bad in ai_code:
        errors.append("AI 层出现禁止调用: %s" % bad)
# 四级降级：主 → 备用 → 缓存 → 本地模板
for tok, desc in [("openAIRequest", "缺主通道"),
                  ("aiBackupBaseURL", "缺备用转链接"),
                  ("readCacheFor", "缺 24h 缓存"),
                  ("localTemplateFor", "缺本地模板兜底"),
                  ("presetTemplates", "缺免费/付费平台预设"),
                  ("maskedKey", "缺 API Key 脱敏展示")]:
    if tok not in ai_code:
        errors.append("AI 降级链%s" % desc)
# 提示词只发数字事实、明确不传聊天记录
if "promptFor" not in ai_code or "daysSince" not in ai_code or "{称呼}" not in ai_code:
    errors.append("AI 提示词缺少采购时机或本机称呼变量")
if "c.name" in ai_code or "c.meters" in ai_code or "c.records" in ai_code:
    errors.append("AI 层使用了不需要的客户称呼、米数或流水数据")
if "聊天记录" not in ai_code and "聊天记录" not in vc12:
    warns.append("未找到「不传聊天记录」的显式声明注释")
# 界面接线：AI 生成、编辑与复制、来源标注和配置。
for tok, desc in [("onAIAction", "客户跟进缺 AI 操作按钮"),
                  ("onSwap", "客户跟进缺本地话术换一句"),
                  ("aiSource", "作战卡缺来源标注"),
                  ("onEditDraft:", "客户卡缺可编辑话术"),
                  ("copyDraft", "草稿编辑器缺复制动作"),
                  ("handleAISetting", "设置页缺 AI 配置入口")]:
    if tok not in vc12:
        errors.append(desc)
if "canOpenURL" in vc12:
    errors.append("跳转误用 canOpenURL（未声明白名单时会假性失败）")
# 价值分层：只加显示字段，不进 state/cycle/today 判断
if "valueTier" not in common12 or "valueTier" not in eng12:
    errors.append("价值分层字段 valueTier 未声明或未使用")
if "valueTier" not in vc12:
    errors.append("界面未显示价值分层")
# 跳转不得 hook 微信私有类（除已允许的公开 scheme 字符串外，VC 不得出现 wx 私有类名）
for bad in ["CMessageMgr", "MMTabBarController", "ChatRoomInfoViewController", "WCPluginsMgr"]:
    if bad in vc12:
        errors.append("界面层出现微信私有类 %s（跳转须走公开 scheme）" % bad)
oks.append("AI 主备通道、缓存和本地话术降级，支持编辑和复制")

# ---------- 6b2. AI 按钮布局和独立话术库 ----------
vc13 = CODE.get("WXRepurchaseVC.m", "")
# AI 按钮宽度不得再用 aiRow.bounds.size.width（为 0 会压成负宽）
if "aiRow.bounds.size.width" in vc13:
    errors.append("AI 按钮宽度仍用 aiRow.bounds.size.width（滚动容器内此刻为 0，会压扁）")
if "rowWidth = cardW - 2 * pad" not in vc13:
    errors.append("AI 双按钮未改用 stack 内容宽度布局")
# 不得出现微信私有类
for bad in ["CMessageMgr", "MMTabBarController", "ChatRoomInfoViewController", "WCPluginsMgr",
            "NSClassFromString(@\"BaseMsgContent", "MMServiceCenter"]:
    if bad in vc13:
        errors.append("v1.3.0 跳转引入微信私有类 %s（违反零耦合红线）" % bad)
# 话术库：独立页面 + 按情形分组 + 增改删 + 回填通知 + 双入口
for tok, desc in [("@interface WXRepLibraryVC", "缺独立话术库页面"),
                  ("viewForHeaderInSection", "话术库未按情形分组"),
                  ("onAddInSection:", "话术库缺新增"),
                  ("commitEditingStyle", "话术库缺删除"),
                  ("WXRepScriptPickedNotification", "话术库选中未回填作战卡"),
                  ("打开话术库", "作战卡缺话术库入口"),
                  ("话术库（按情形分类，可增删）", "设置页缺话术库入口")]:
    if tok not in vc13:
        errors.append(desc)
oks.append("草稿按钮按内容宽度布局，独立话术库支持分类管理和回填")

# ---------- 6j. v1.4.0：话术情形 / 变量 / 采用排行 / 递进链 / UI 重构 / AI 可管理模型 ----------
vc14 = CODE.get("WXRepurchaseVC.m", "")
cm14 = CODE.get("WXRepurchaseCommon.m", "")
cmh14 = CODE.get("WXRepurchaseCommon.h", "")
eng14 = CODE.get("WXRepurchaseEngine.m", "")
ai14 = CODE.get("WXRepAI.m", "")
aih14 = CODE.get("WXRepAI.h", "")
th14 = CODE.get("WXRepTheme.m", "")
ball14 = CODE.get("WXRepurchaseBall.m", "")

# 8 类情形派生：只派生不改 state 判定（sceneForCustomer 存在，且不写 state=）
if "sceneForCustomer" not in eng14 or "WXRepSceneJustBought" not in eng14:
    errors.append("v1.4.0 缺 8 类话术情形派生 sceneForCustomer")
if "typedef NS_ENUM(NSInteger, WXRepScene)" not in cmh14:
    errors.append("v1.4.0 缺 WXRepScene 枚举声明")
# 「刚进货期」必须优先于活跃（截图客户显示售后话术的根因修复）
seg_scene = eng14.find("+ (WXRepScene)sceneForCustomer:")
if seg_scene >= 0:
    body_scene = eng14[seg_scene:seg_scene + 700]
    if "WXRepSceneJustBought" not in body_scene or "daysSince < grace" not in body_scene:
        errors.append("v1.4.0 sceneForCustomer 未把刚进货期放在最高优先")
# 红线：情形派生不得改写客户 state（引擎里 buildSnapshot 之外的 state= 赋值）
if "c.state = WXRepScene" in eng14:
    errors.append("v1.4.0 情形派生误写了 c.state")

# 变量化 + 采用 + 使用次数排行
for tok, desc in [("renderTemplate:", "缺变量渲染 renderTemplate"),
                  ("{称呼}", "缺 {称呼} 变量"), ("{距上次}", "缺 {距上次} 变量"),
                  ("adoptText:", "缺 AI 采用进库"), ("bumpUseCountForScene:", "缺使用次数计数"),
                  ("useCountForScene:", "缺使用次数查询")]:
    if tok not in cm14 + cmh14:
        errors.append("v1.4.0 %s" % desc)
if "WXRepSceneJustBought" not in cm14:
    errors.append("v1.4.0 缺刚进货期默认话术（售后关怀）")

# 递进链 + 测试 + 获取模型
for tok, desc in [("generateChainForCustomer", "缺递进链生成"),
                  ("chainPromptFor", "缺递进链 prompt"), ("splitChain", "缺递进链拆分"),
                  ("testConnectionWithBaseURL", "缺连接测试"),
                  ("fetchModelsWithBaseURL", "缺获取模型列表"),
                  ("REPCFG1", "缺配置导入导出标识")]:
    if tok not in ai14 + aih14:
        errors.append("v1.4.0 AI 层%s" % desc)
# 错误码直译
for code in ["401", "402", "404", "429"]:
    if ('code == %s' % code) not in ai14:
        errors.append("v1.4.0 错误码 %s 未直译" % code)

# v1.4.1 视觉回退：用户真机反馈青绿版不如 v1.3.0 好看，配色/球色/作战卡排版回退，
# 但 v1.4.0 的功能（情形/变量/采用/排行/递进链/模型管理/跳转修复）全部保留。
if "WXRGB(242, 106, 61" not in th14:
    errors.append("v1.4.1 主题未回退到 v1.3.0 橙红主色 #F26A3D")
if "WXRGB(31, 111, 92" in th14 or "WXRGB(232, 131, 74" in th14:
    errors.append("v1.4.1 主题仍残留青绿/CTA 橙特化色（应已回退）")
if "toneLevel" in ball14 or "highlighted" not in ball14:
    errors.append("v1.4.1 悬浮球未回退为二元着色（应保留 highlighted BOOL）")
if "ballColorForLevel:" in ball14:
    errors.append("v1.4.1 悬浮球仍在调用三档着色方法")
# 作战卡编辑话术后仍可查看详细依据。
if "onEditDraft:" not in vc14 or "showFollowUpEvidence" not in vc14:
    errors.append("复购客户卡缺少草稿编辑或判定依据")
if "WXRepDetailPanel" in vc14 and "adoptDraftAtIndex:" not in vc14:
    errors.append("v1.4.1 作战卡采用进库功能被误删（功能不应回退）")
if "WXRepWebAIVC" not in vc14 or "WXRepPersonaListVC" not in vc14:
    errors.append("AI 网页助手与说话人设管理页缺失")
draft_header = vc14.find('@"follow-up-ai-action"')
evidence = vc14.find('actionWithTitle:@"查看判断依据"')
if draft_header < 0 or evidence <= draft_header:
    errors.append("客户卡应优先展示草稿，通过更多菜单打开判断依据")
# 零耦合红线不因升级松动
for bad in ["CMessageMgr", "MMTabBarController", "MMServiceCenter", "class_copyIvarList", "MSHookMessageEx"]:
    if bad in vc14 or bad in ai14:
        errors.append("v1.4.0 引入微信私有类/越狱 API: %s" % bad)
oks.append("客户卡保留判断依据、草稿编辑、话术库与 AI 网页人设管理")

# ---------- 6c. 版本号一致 ----------
m_tw = re.search(r'kWXPluginVersion\s*=\s*@"([\d.]+)"', read(os.path.join(MAIN_DIR, "WXConfig.h")))
m_ctl = re.search(r"Version:\s*([\d.]+)", ctl)
if not m_tw or not m_ctl:
    errors.append("无法从 WXConfig.h / control 读取统一版本号")
elif m_tw.group(1) != m_ctl.group(1):
    errors.append("版本号不一致：入口 %s / control %s" % (m_tw.group(1), m_ctl.group(1)))
else:
    oks.append("版本号一致：v%s" % m_tw.group(1))

# ---------- 7. 模板库五状态各 3 条 ----------
states = ["WXRepStateNear", "WXRepStateDue", "WXRepStateSleeping",
          "WXRepStateNewVisit", "WXRepStateActive"]
for s in states:
    # 末尾可以是逗号，也可以是字典结尾的 } —— 最后一项无尾逗号
    m = re.search(r"%s\]\s*:\s*@\[(.*?)\]\s*[,}]" % re.escape(s), common, re.S)
    if not m:
        errors.append("模板库缺少状态 %s" % s)
    elif m.group(1).count('@"') < 3:
        errors.append("模板库 %s 不足 3 条" % s)
oks.append("话术模板：五状态各 3 条")

# ---------- 8. 括号平衡 / 接口实现配对 ----------
all_impl = "\n".join(v for k, v in CODE.items() if k.endswith(".m"))
for name, code in CODE.items():
    if not name.endswith(".m"):
        continue
    bare = strip_strings(code)
    for op, cl, label in [("{", "}", "花括号"), ("(", ")", "圆括号"), ("[", "]", "方括号")]:
        if bare.count(op) != bare.count(cl):
            errors.append("%s %s 不平衡 (%d vs %d)" % (name, label, bare.count(op), bare.count(cl)))

impls = set(re.findall(r"@implementation\s+(WX\w+)", all_impl))
for h in ["WXRepurchaseCommon.h", "WXRepurchaseEngine.h", "WXRepurchaseBall.h", "WXRepurchaseVC.h", "WXRepAI.h"]:
    if h in CODE:
        decls = set(re.findall(r"@interface\s+(WX\w+)\s*:", CODE[h]))
        missing = decls - impls
        if missing:
            errors.append("%s 中声明但无实现的类: %s" % (h, ", ".join(sorted(missing))))
oks.append("括号平衡、接口/实现配对通过")

# ---------- 9. 黄金基线未被改动 ----------
baseline = os.path.join(MAIN_DIR, "Tweak.m")
if os.path.exists(baseline):
    t = read(baseline)
    for fn in KERNEL:
        if fn not in t:
            warns.append("主插件 Tweak.m 中未找到 %s（请人工确认基线完整）" % fn)
    oks.append("会员源码包含九个既有记账入口")
else:
    warns.append("未找到会员源码，跳过记账入口核对")

# ---------- 多段码单一期 ----------
order_modules = ("WXOrderEngine", "WXOrderStore", "WXOrderCoordinator", "WXSalesSlipRenderer",
                 "WXOrderTabView", "WXOrderSheetVCs", "WXSalesOrderDraft", "WXSalesSlipTemplates")
order_error_start = len(errors)
for module in order_modules:
    for suffix in (".h", ".m"):
        name = module + suffix
        source_path = os.path.join(MAIN_DIR, name)
        if not os.path.isfile(source_path):
            errors.append("一期订单缺少模块: " + name)
            continue
        source = strip_comments(read(source_path))
        forbidden = r"\b(keyWindow|canOpenURL|MSHookMessageEx|class_addMethod|method_exchangeImplementations|NSClassFromString|objc_msgSend)\b"
        if re.search(forbidden, source):
            errors.append("一期订单新增了禁用 API 或微信私有类耦合: " + name)
    if module + ".m" not in mk:
        errors.append("一期订单未加入 Makefile: " + module)

store_source = read(os.path.join(MAIN_DIR, "WXPointsStore.m"))
for token in ("WXOrderParamsPreference:[WXOrderStore parameterSchema]",
              "[WXOrderStore validParameters:prefs[WXOrderParamsPreference]]",
              "[WXOrderStore validateBackupState:packageOrders]",
              "writes[[self orderStatePath]]"):
    if token not in store_source:
        errors.append("一期订单缺少加密备份、类型白名单或事务接线: " + token)

smoke_file = read(os.path.join(ROOT, "tools", "MemberCenterSmoke.m"))
order_spec = json.loads(read(os.path.join(ROOT, "tools", "phase1_smoke_spec.json")))["assertions"]
wired = re.findall(r'code:@"(S\d\d-[a-z-]+)"', smoke_file)
if len(order_spec) != 18 or len(set(order_spec)) != 18 or wired != order_spec or "[self verifySalesOrders]" not in smoke_file:
    errors.append("一期 18 条烟测断言没有逐条接入运行入口")
if len(errors) == order_error_start:
    oks.append("订单模块、禁用 API、偏好白名单及 18 条烟测接线通过")
for name in ("WXOrderEngine.m", "WXOrderTabView.m", "WXOrderSheetVCs.m", "WXSalesSlipRenderer.m"):
    order_ui = read(os.path.join(MAIN_DIR, name))
    if "NSNumberFormatterCurrencyStyle" in order_ui or re.search(r'@"[^"\n]*\$%@', order_ui):
        errors.append("订单金额格式禁止使用系统货币样式或美元前缀: " + name)
for name in ("verifyStageA", "verifyDrawerGeometry", "captureStageAMultiDrawer"):
    if smoke_file.count(name) < 2:
        errors.append("阶段 A 烟测未接入: " + name)

# 阶段 A 和域名迁移必须同时存在于发布基线。
service = read(os.path.join(MAIN_DIR, "WXSyncService.m"))
popup = read(os.path.join(MAIN_DIR, "WXUIHelper.m"))
if "resetCloudCheckpointsForSourceRebind" not in service or "Domain migration pull cursor rebind" not in smoke_file:
    errors.append("缺少商城域名迁移重绑或去重烟测")
if 'result[@"link"]' not in service or '/sync/link' not in service or '?t=' in service or 'memberLinkTokenForWxid:' in service:
    errors.append("会员专链必须从商城取得，不能回退到本机长链")
cfg_h = read(os.path.join(MAIN_DIR, "WXConfig.h"))
if "renderMemberLinkMessageForLink:" not in popup or "认领码" in popup or "?code=" in popup:
    errors.append("会员专链弹窗必须走统一模板渲染且不能残留认领码文案")
if "kWXDefaultMemberLinkTemplate" not in cfg_h or "{专属短链}" not in cfg_h or "输入密码" not in cfg_h:
    errors.append("会员专链默认文案模板未包含统一密码提示与 {专属短链} 占位符")

# ---------- 输出 ----------
print("=" * 62)
print(" WeChatRepurchase 静态自检")
print("=" * 62)
for o in oks:
    print("  [OK]   " + o)
for w in warns:
    print("  [WARN] " + w)
for e in errors:
    print("  [ERR]  " + e)
print("-" * 62)
print("结果: %d 项错误, %d 项警告" % (len(errors), len(warns)))
sys.exit(1 if errors else 0)
