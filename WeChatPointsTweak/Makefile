# ============================================================
# WeChatMemberCenter - 会员账本、复购与周榜
# 纯 Objective-C Runtime 实现，不依赖 Cydia Substrate / 越狱环境
# 产出一个 .dylib，用注入工具打包进巨魔版微信 IPA
# ============================================================

export THEOS ?= /opt/theos

ARCHS = arm64
TARGET = iphone:clang:latest:14.0

include $(THEOS)/makefiles/common.mk

# 注意：这里用 library.mk 而不是 tweak.mk
# tweak.mk 会强制链接 libsubstrate.dylib，巨魔环境没有这个库，会导致插件加载失败
LIBRARY_NAME = WeChatMemberCenter
WeChatMemberCenter_FILES = Tweak.m WXPointsStore.m WXSyncService.m WXMemberCommand.m WXSettings.m WXSettingsVC.m WXSettingsHubVC.m WXMemberWorkbenchVC.m WXMemberCustomerVC.m WXContactHelper.m WXInputHelper.m WXAppLock.m WXUIHelper.m WXPluginRegister.m WXPluginBridge.m \
    ../Repurchase/RepurchaseTweak.m ../Repurchase/WXRepurchaseCommon.m ../Repurchase/WXRepTheme.m ../Repurchase/WXRepContactName.m \
    ../Repurchase/WXRepurchaseEngine.m ../Repurchase/WXRepurchaseBall.m ../Repurchase/WXRepAI.m ../Repurchase/WXRepurchaseVC.m
WeChatMemberCenter_FILES += WXFreightStore.m WXFreightFormVC.m WXMemberUI.m
WeChatMemberCenter_FILES += WXOrderEngine.m WXOrderStore.m WXOrderCoordinator.m WXSalesSlipRenderer.m WXOrderTabView.m WXOrderSheetVCs.m WXSalesOrderDraft.m WXSalesSlipTemplates.m
WeChatMemberCenter_FRAMEWORKS = Foundation UIKit CoreGraphics QuartzCore Security Photos

# 体积优化：按函数/数据分段 + 链接期死代码消除 + 剥离本地符号
WeChatMemberCenter_CFLAGS = -fobjc-arc -Wno-unused-parameter -Wno-objc-method-access -Os -ffunction-sections -fdata-sections
WeChatMemberCenter_LDFLAGS += -Wl,-dead_strip -Wl,-x

include $(THEOS_MAKE_PATH)/library.mk
