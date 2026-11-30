//
//  WXInputHelper.h
//  WeChatPoints
//
//  把文本填进微信当前聊天页的输入框（不自动发送，由你确认）。
//

#import <Foundation/Foundation.h>

@class UITextView;
@class UIViewController;

/// A weak reference to the input field and screen associated with a command.
@interface WXNoticeComposerContext : NSObject
+ (instancetype)captureInController:(UIViewController *)controller
    command:(NSString *)command allowEmpty:(BOOL)allowEmpty;
- (BOOL)replaceWithText:(NSString *)text inController:(UIViewController *)controller
    allowEmpty:(BOOL)allowEmpty;
@end

@interface WXInputHelper : NSObject

/// 把 text 填进当前聊天输入框。返回 YES 表示找到输入框并填入。
/// 填入方式会触发微信的 delegate，使其正确刷新"发送"按钮状态。
+ (BOOL)fillInputWithText:(NSString *)text;

/// 清空当前输入框（用于防止 #加100 这种管理指令误发给客户）
+ (BOOL)clearInput;

/// 读取当前主输入框的文本（聊天输入框）。找不到返回 nil。
+ (NSString *)currentInputText;

/// 针对指定 textView 直接设置文本（输入即处理时用，避免误操作别的输入框）
+ (BOOL)setTextView:(UITextView *)tv text:(NSString *)text;

/// 判断某个 textView 是否为聊天主输入框（尺寸较大 / 类名 MMGrowTextView 等）
+ (BOOL)isChatInputView:(UITextView *)tv;

@end
