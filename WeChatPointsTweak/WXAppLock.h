//
//  WXAppLock.h
//  WeChatPoints
//
//  管理密码：SHA256 + 随机 salt 哈希存储，不保存明文。
//  支持单次会话临时免密（减少高频看单打断）与高危操作强制二次校验。
//

#import <Foundation/Foundation.h>

@interface WXAppLock : NSObject

+ (instancetype)shared;

/// 是否已设置密码
@property (nonatomic, readonly) BOOL isPasswordSet;

/// 密码提示语（忘记密码时显示）
@property (nonatomic, readonly) NSString *passwordHint;

/// 会话级临时免密时长（分钟）：0=每次均需验证，默认 15 分钟；微信退入后台自动失效
@property (nonatomic, assign) NSInteger sessionGraceMinutes;

/// 主动失效当前免密会话
- (void)invalidateSession;
@property (nonatomic, readonly) BOOL orderActionAuthorized;
- (void)verifyOrderAction:(void (^)(BOOL authorized))completion;
#if WX_SMOKE_TEST
- (void)verifyOrderActionForSmoke:(NSString *)password completion:(void (^)(BOOL authorized))completion;
#endif

/// 首次设置密码（同时可绑定密保问题/答案、备用码）。已有密码时请用 changePassword。
- (void)setPassword:(NSString *)password
               hint:(NSString *)hint
    securityQuestion:(NSString *)question
    securityAnswer:(NSString *)answer
         backupCode:(NSString *)backupCode;

/// 兼容旧调用：仅设置密码+提示（不设密保）
- (void)setPassword:(NSString *)password hint:(NSString *)hint;

/// 更新密码；preserve=YES 时保留未重新填写的提示语、密保和备用码
- (void)updatePassword:(NSString *)password
                  hint:(NSString *)hint
      securityQuestion:(NSString *)question
        securityAnswer:(NSString *)answer
            backupCode:(NSString *)backupCode
    preserveUnmodified:(BOOL)preserve;

/// 修改密码：必须先验证旧密码，验证通过才真正写入。返回是否成功
- (BOOL)changePassword:(NSString *)oldPassword
           newPassword:(NSString *)newPassword
                  hint:(NSString *)hint
       securityQuestion:(NSString *)question
       securityAnswer:(NSString *)answer
            backupCode:(NSString *)backupCode;

/// 直接校验密码（用于面板内的二次确认）
- (BOOL)verifyPassword:(NSString *)password;

#pragma mark - 密保 / 备用码找回

@property (nonatomic, readonly) BOOL hasSecurityQuestion;
@property (nonatomic, readonly) NSString *securityQuestion;
@property (nonatomic, readonly) BOOL hasBackupCode;

/// 校验密保答案（忽略大小写和首尾空格）
- (BOOL)verifySecurityAnswer:(NSString *)answer;
/// 校验备用码
- (BOOL)verifyBackupCode:(NSString *)code;
/// 用密保答案或备用码重置密码（进入重置流程后调用）。返回是否成功
- (BOOL)resetPassword:(NSString *)newPassword hint:(NSString *)hint;

/// 生成一个随机 12 位备用码（如 ABCD-EFGH-1234），展示给用户抄写
+ (NSString *)generateBackupCode;

/// 常规校验（受 sessionGraceMinutes 临时免密保护）。completion 在主线程回调。
- (void)verifyWithCompletion:(void (^)(BOOL ok))completion;

/// 严格校验（高危操作：批量发/扣运费、删除客户、清空数据、导出榜单，始终强制输密）。
- (void)verifyStrictlyWithCompletion:(void (^)(BOOL ok))completion;

/// 清除密码（仅在已通过验证的上下文中调用）
- (void)removePassword;

/// 密码文件路径（忘记密码时可按此路径手动删除文件）
- (NSString *)lockFilePath;

@end
