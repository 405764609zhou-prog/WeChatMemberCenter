//
//  WXAppLock.m
//  WeChatPoints
//
//  自带 SHA256 实现，避免依赖 CommonCrypto 头文件（Linux 交叉编译更稳）。
//

#import "WXMemberUI.h"
#import "WXAppLock.h"
#import "WXConfig.h"
#import "WXUIHelper.h"
#import <UIKit/UIKit.h>
#import <stdint.h>
#import <string.h>

static NSString * const kWXAppLockGraceMinutesKey = @"WXP_AppLockGraceMinutes";

#pragma mark - 轻量 SHA256（纯 C，无外部依赖）

typedef struct {
    uint32_t state[8];
    uint8_t  buffer[64];
    size_t   bufferLen;
    uint64_t bitLen;
} WXSHA256Ctx;

static const uint32_t wxK256[64] = {
    0x428a2f98,0x71374491,0xb5c0fbcf,0xe9b5dba5,0x3956c25b,0x59f111f1,0x923f82a4,0xab1c5ed5,
    0xd807aa98,0x12835b01,0x243185be,0x550c7dc3,0x72be5d74,0x80deb1fe,0x9bdc06a7,0xc19bf174,
    0xe49b69c1,0xefbe4786,0x0fc19dc6,0x240ca1cc,0x2de92c6f,0x4a7484aa,0x5cb0a9dc,0x76f988da,
    0x983e5152,0xa831c66d,0xb00327c8,0xbf597fc7,0xc6e00bf3,0xd5a79147,0x06ca6351,0x14292967,
    0x27b70a85,0x2e1b2138,0x4d2c6dfc,0x53380d13,0x650a7354,0x766a0abb,0x81c2c92e,0x92722c85,
    0xa2bfe8a1,0xa81a664b,0xc24b8b70,0xc76c51a3,0xd192e819,0xd6990624,0xf40e3585,0x106aa070,
    0x19a4c116,0x1e376c08,0x2748774c,0x34b0bcb5,0x391c0cb3,0x4ed8aa4a,0x5b9cca4f,0x682e6ff3,
    0x748f82ee,0x78a5636f,0x84c87814,0x8cc70208,0x90befffa,0xa4506ceb,0xbef9a3f7,0xc67178f2
};

#define WXROR(x,n) (((x) >> (n)) | ((x) << (32 - (n))))

static void wxsha256_compress(WXSHA256Ctx *c, const uint8_t *block) {
    uint32_t w[64];
    for (int i = 0; i < 16; i++) {
        w[i] = ((uint32_t)block[i*4] << 24) | ((uint32_t)block[i*4+1] << 16) |
               ((uint32_t)block[i*4+2] << 8)  | (uint32_t)block[i*4+3];
    }
    for (int i = 16; i < 64; i++) {
        uint32_t s0 = WXROR(w[i-15],7) ^ WXROR(w[i-15],18) ^ (w[i-15] >> 3);
        uint32_t s1 = WXROR(w[i-2],17) ^ WXROR(w[i-2],19) ^ (w[i-2] >> 10);
        w[i] = w[i-16] + s0 + w[i-7] + s1;
    }
    uint32_t a=c->state[0], b=c->state[1], cc=c->state[2], d=c->state[3];
    uint32_t e=c->state[4], f=c->state[5], g=c->state[6], h=c->state[7];
    for (int i = 0; i < 64; i++) {
        uint32_t S1 = WXROR(e,6) ^ WXROR(e,11) ^ WXROR(e,25);
        uint32_t ch = (e & f) ^ ((~e) & g);
        uint32_t t1 = h + S1 + ch + wxK256[i] + w[i];
        uint32_t S0 = WXROR(a,2) ^ WXROR(a,13) ^ WXROR(a,22);
        uint32_t maj = (a & b) ^ (a & cc) ^ (b & cc);
        uint32_t t2 = S0 + maj;
        h=g; g=f; f=e; e=d+t1; d=cc; cc=b; b=a; a=t1+t2;
    }
    c->state[0]+=a; c->state[1]+=b; c->state[2]+=cc; c->state[3]+=d;
    c->state[4]+=e; c->state[5]+=f; c->state[6]+=g; c->state[7]+=h;
}

static void wxsha256_init(WXSHA256Ctx *c) {
    c->state[0]=0x6a09e667; c->state[1]=0xbb67ae85;
    c->state[2]=0x3c6ef372; c->state[3]=0xa54ff53a;
    c->state[4]=0x510e527f; c->state[5]=0x9b05688c;
    c->state[6]=0x1f83d9ab; c->state[7]=0x5be0cd19;
    c->bufferLen = 0; c->bitLen = 0;
}

static void wxsha256_update(WXSHA256Ctx *c, const void *data, size_t len) {
    const uint8_t *p = (const uint8_t *)data;
    c->bitLen += (uint64_t)len * 8;
    while (len > 0) {
        size_t take = 64 - c->bufferLen;
        if (take > len) take = len;
        memcpy(c->buffer + c->bufferLen, p, take);
        c->bufferLen += take;
        p += take; len -= take;
        if (c->bufferLen == 64) {
            wxsha256_compress(c, c->buffer);
            c->bufferLen = 0;
        }
    }
}

static void wxsha256_final(WXSHA256Ctx *c, uint8_t out[32]) {
    uint64_t totalBits = c->bitLen;
    uint8_t pad = 0x80;
    wxsha256_update(c, &pad, 1);
    uint8_t zero = 0;
    while (c->bufferLen != 56) wxsha256_update(c, &zero, 1);
    uint8_t tail[8];
    for (int i = 0; i < 8; i++) tail[i] = (uint8_t)(totalBits >> (56 - 8*i));
    wxsha256_update(c, tail, 8);
    for (int i = 0; i < 8; i++) {
        out[i*4]   = (uint8_t)(c->state[i] >> 24);
        out[i*4+1] = (uint8_t)(c->state[i] >> 16);
        out[i*4+2] = (uint8_t)(c->state[i] >> 8);
        out[i*4+3] = (uint8_t)(c->state[i]);
    }
}

static NSString *WXSHA256Hex(NSString *s) {
    WXSHA256Ctx ctx; wxsha256_init(&ctx);
    NSData *d = [s dataUsingEncoding:NSUTF8StringEncoding];
    wxsha256_update(&ctx, d.bytes, d.length);
    uint8_t out[32]; wxsha256_final(&ctx, out);
    NSMutableString *hex = [NSMutableString stringWithCapacity:64];
    for (int i = 0; i < 32; i++) [hex appendFormat:@"%02x", out[i]];
    return hex;
}

#pragma mark - WXAppLock

@interface WXAppLock ()
@property (nonatomic, strong) NSMutableDictionary *store;
@property (nonatomic, assign) NSTimeInterval lastVerifiedAt;
@property (nonatomic) BOOL verifyingOrderAction;
- (void)presentForgotFlowWithCompletion:(void (^)(BOOL ok))completion;
- (void)finishResetAuthorized:(BOOL)authorized completion:(void (^)(BOOL ok))completion;
- (void)presentResetWithQuestionCompletion:(void (^)(BOOL ok))completion;
- (void)presentResetWithBackupCodeCompletion:(void (^)(BOOL ok))completion;
@end

@implementation WXAppLock

+ (instancetype)shared {
    static WXAppLock *inst;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ inst = [[self alloc] init]; });
    return inst;
}

- (instancetype)init {
    if (self = [super init]) {
        _store = [NSMutableDictionary dictionaryWithContentsOfFile:[self lockFilePath]] ?: [NSMutableDictionary dictionary];
        _lastVerifiedAt = 0;
        NSNotificationCenter *notifications = NSNotificationCenter.defaultCenter;
        [notifications addObserver:self selector:@selector(protectedSessionDidEnd:)
            name:UIApplicationDidEnterBackgroundNotification object:nil];
        [notifications addObserver:self selector:@selector(protectedSessionDidEnd:)
            name:UIApplicationProtectedDataWillBecomeUnavailable object:nil];
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)protectedSessionDidEnd:(NSNotification *)notification {
    [self invalidateSession];
}

- (NSInteger)sessionGraceMinutes {
    NSUserDefaults *ud = NSUserDefaults.standardUserDefaults;
    if (![ud objectForKey:kWXAppLockGraceMinutesKey]) return 15;
    NSInteger v = [ud integerForKey:kWXAppLockGraceMinutesKey];
    return (v >= 0 && v <= 120) ? v : 15;
}

- (void)setSessionGraceMinutes:(NSInteger)minutes {
    NSInteger clamped = MAX(0, MIN(120, minutes));
    [NSUserDefaults.standardUserDefaults setInteger:clamped forKey:kWXAppLockGraceMinutesKey];
    if (clamped == 0) self.lastVerifiedAt = 0;
}

- (void)invalidateSession {
    self.lastVerifiedAt = 0;
    self.verifyingOrderAction = NO;
}

- (BOOL)orderActionAuthorized {
    return NSThread.isMainThread && self.isPasswordSet && self.verifyingOrderAction &&
        UIApplication.sharedApplication.applicationState == UIApplicationStateActive &&
        UIApplication.sharedApplication.protectedDataAvailable;
}

- (void)verifyOrderAction:(void (^)(BOOL))completion {
    if (!self.isPasswordSet) { completion(NO); return; }
    [self verifyWithCompletion:^(BOOL ok) {
        [self useOrderAuthorization:ok completion:completion];
    }];
}

- (void)useOrderAuthorization:(BOOL)verified completion:(void (^)(BOOL))completion {
    self.verifyingOrderAction = verified;
    @try {
        completion(self.orderActionAuthorized);
    } @finally {
        self.verifyingOrderAction = NO;
    }
}

#if WX_SMOKE_TEST
- (void)verifyOrderActionForSmoke:(NSString *)password completion:(void (^)(BOOL))completion {
    [self useOrderAuthorization:[self verifyPassword:password] completion:completion];
}
#endif

- (BOOL)isWithinSessionGrace {
    NSInteger mins = self.sessionGraceMinutes;
    if (mins <= 0 || self.lastVerifiedAt <= 0) return NO;
    NSTimeInterval now = NSDate.date.timeIntervalSinceReferenceDate;
    return (now - self.lastVerifiedAt) < (NSTimeInterval)(mins * 60);
}

- (NSString *)lockFilePath {
    NSString *base = NSHomeDirectory();
    if (kWXAppGroupID.length > 0) {
        NSURL *u = [[NSFileManager defaultManager]
                    containerURLForSecurityApplicationGroupIdentifier:kWXAppGroupID];
        if (u) base = u.path;
    }
    NSString *dir = [base stringByAppendingPathComponent:@"Library/WeChatPoints"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir
                              withIntermediateDirectories:YES attributes:nil error:nil];
    return [dir stringByAppendingPathComponent:@"wxlock.plist"];
}

- (BOOL)isPasswordSet {
    return [self.store[@"hash"] length] > 0;
}

- (NSString *)passwordHint {
    return [self.store[@"hint"] length] ? self.store[@"hint"] : @"（未设置提示）";
}

static NSString *WXHashSecret(NSString *secret, NSString *salt) {
    return WXSHA256Hex([NSString stringWithFormat:@"%@|%@", secret ?: @"", salt ?: @""]);
}

static NSString *WXNormalizeSecret(NSString *s) {
    NSString *t = [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    return [t lowercaseString];
}

- (void)updatePassword:(NSString *)password
                  hint:(NSString *)hint
      securityQuestion:(NSString *)question
        securityAnswer:(NSString *)answer
            backupCode:(NSString *)backupCode
    preserveUnmodified:(BOOL)preserve {
    NSDictionary *snapshot = [self.store copy];
    NSString *salt = [[NSUUID UUID] UUIDString];
    self.store[@"salt"] = salt;
    self.store[@"hash"] = WXHashSecret(password, salt);
    if (!preserve || hint.length > 0) {
        self.store[@"hint"] = hint ?: @"";
    }
    if (!preserve) {
        self.store[@"secQ"] = question ?: @"";
        if (answer.length > 0) {
            self.store[@"secSalt"] = [[NSUUID UUID] UUIDString];
            self.store[@"secAnsHash"] = WXHashSecret(WXNormalizeSecret(answer), self.store[@"secSalt"]);
        } else {
            [self.store removeObjectsForKeys:@[@"secSalt", @"secAnsHash"]];
        }
    } else if (question.length > 0 && answer.length > 0) {
        self.store[@"secQ"] = question;
        self.store[@"secSalt"] = [[NSUUID UUID] UUIDString];
        self.store[@"secAnsHash"] = WXHashSecret(WXNormalizeSecret(answer), self.store[@"secSalt"]);
    }
    if (!preserve) {
        if (backupCode.length > 0) {
            NSString *normBackup = [[WXNormalizeSecret(backupCode) stringByReplacingOccurrencesOfString:@"-" withString:@""]
                stringByReplacingOccurrencesOfString:@" " withString:@""];
            self.store[@"bkSalt"] = [[NSUUID UUID] UUIDString];
            self.store[@"bkHash"] = WXHashSecret(normBackup, self.store[@"bkSalt"]);
        } else {
            [self.store removeObjectsForKeys:@[@"bkSalt", @"bkHash"]];
        }
    } else if (backupCode.length > 0) {
        NSString *normBackup = [[WXNormalizeSecret(backupCode) stringByReplacingOccurrencesOfString:@"-" withString:@""]
            stringByReplacingOccurrencesOfString:@" " withString:@""];
        self.store[@"bkSalt"] = [[NSUUID UUID] UUIDString];
        self.store[@"bkHash"] = WXHashSecret(normBackup, self.store[@"bkSalt"]);
    }
    if (![self.store writeToFile:[self lockFilePath] atomically:YES]) {
        [self.store setDictionary:snapshot];
        NSLog(@"[WeChatPoints] lock write failed, rolled back in memory");
    } else {
        self.lastVerifiedAt = NSDate.date.timeIntervalSinceReferenceDate;
    }
}

- (void)setPassword:(NSString *)password
               hint:(NSString *)hint
    securityQuestion:(NSString *)question
    securityAnswer:(NSString *)answer
         backupCode:(NSString *)backupCode {
    [self updatePassword:password hint:hint securityQuestion:question securityAnswer:answer
              backupCode:backupCode preserveUnmodified:NO];
}

- (void)setPassword:(NSString *)password hint:(NSString *)hint {
    [self setPassword:password hint:hint securityQuestion:nil securityAnswer:nil backupCode:nil];
}

- (BOOL)changePassword:(NSString *)oldPassword
           newPassword:(NSString *)newPassword
                  hint:(NSString *)hint
       securityQuestion:(NSString *)question
       securityAnswer:(NSString *)answer
            backupCode:(NSString *)backupCode {
    if (![self verifyPassword:oldPassword]) return NO;
    if (newPassword.length < 4) return NO;
    [self setPassword:newPassword hint:hint securityQuestion:question securityAnswer:answer backupCode:backupCode];
    return YES;
}

- (BOOL)verifyPassword:(NSString *)password {
    if (!self.isPasswordSet) return YES;
    NSString *salt = self.store[@"salt"] ?: @"";
    NSString *expect = self.store[@"hash"];
    NSString *got = WXHashSecret(password, salt);
    return [got isEqualToString:expect];
}

#pragma mark - 密保 / 备用码

- (BOOL)hasSecurityQuestion {
    return [self.store[@"secQ"] length] > 0 && [self.store[@"secAnsHash"] length] > 0;
}

- (NSString *)securityQuestion {
    return self.store[@"secQ"] ?: @"";
}

- (BOOL)hasBackupCode {
    return [self.store[@"bkHash"] length] > 0;
}

- (BOOL)verifySecurityAnswer:(NSString *)answer {
    if (!self.hasSecurityQuestion) return NO;
    NSString *got = WXHashSecret(WXNormalizeSecret(answer), self.store[@"secSalt"] ?: @"");
    return [got isEqualToString:self.store[@"secAnsHash"]];
}

- (BOOL)verifyBackupCode:(NSString *)code {
    if (!self.hasBackupCode) return NO;
    NSString *cleaned = [[WXNormalizeSecret(code) stringByReplacingOccurrencesOfString:@"-" withString:@""]
        stringByReplacingOccurrencesOfString:@" " withString:@""];
    NSString *got = WXHashSecret(cleaned, self.store[@"bkSalt"] ?: @"");
    return [got isEqualToString:self.store[@"bkHash"]];
}

- (BOOL)resetPassword:(NSString *)newPassword hint:(NSString *)hint {
    if (newPassword.length < 4) return NO;
    NSDictionary *snapshot = [self.store copy];
    NSString *salt = [[NSUUID UUID] UUIDString];
    self.store[@"salt"] = salt;
    self.store[@"hash"] = WXHashSecret(newPassword, salt);
    if (hint) self.store[@"hint"] = hint;
    if (![self.store writeToFile:[self lockFilePath] atomically:YES]) {
        [self.store setDictionary:snapshot];
        return NO;
    }
    self.lastVerifiedAt = NSDate.date.timeIntervalSinceReferenceDate;
    return YES;
}

+ (NSString *)generateBackupCode {
    NSString *chars = @"ABCDEFGHJKLMNPQRSTUVWXYZ23456789";
    NSMutableString *s = [NSMutableString string];
    for (int i = 0; i < 12; i++) {
        uint32_t idx = arc4random_uniform((uint32_t)chars.length);
        [s appendFormat:@"%c", [chars characterAtIndex:idx]];
        if (i == 3 || i == 7) [s appendString:@"-"];
    }
    return s;
}

- (void)removePassword {
    [self.store removeAllObjects];
    self.lastVerifiedAt = 0;
    [[NSFileManager defaultManager] removeItemAtPath:[self lockFilePath] error:nil];
}

- (void)verifyWithCompletion:(void (^)(BOOL ok))completion {
    [self verifyStrictly:NO completion:completion];
}

- (void)verifyStrictlyWithCompletion:(void (^)(BOOL ok))completion {
    [self verifyStrictly:YES completion:completion];
}

- (void)verifyStrictly:(BOOL)strict completion:(void (^)(BOOL ok))completion {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self verifyStrictly:strict completion:completion];
        });
        return;
    }
    if (!self.isPasswordSet) {
        if (completion) completion(YES);
        return;
    }
    if (!strict && [self isWithinSessionGrace]) {
        if (completion) completion(YES);
        return;
    }
    UIViewController *host = [WXUIHelper topViewController];
    if (!host) { if (completion) completion(NO); return; }

    NSInteger mins = self.sessionGraceMinutes;
    NSString *msg = strict
        ? @"当前为敏感操作，请输入管理密码确认"
        : (mins > 0
           ? [NSString stringWithFormat:@"验证通过后 %ld 分钟内免重复输入", (long)mins]
           : @"请输入会员插件管理密码");

    UIAlertController *ac = [WXMemberUI alertControllerWithTitle:@"管理密码"
                                                         message:msg
                                                  preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.secureTextEntry = YES;
        tf.placeholder = @"输入管理密码";
        tf.returnKeyType = UIReturnKeyDone;
    }];
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:^(UIAlertAction *a) {
        if (completion) completion(NO);
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"忘记密码" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [self presentForgotFlowWithCompletion:completion];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"确认" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSString *pwd = ac.textFields.firstObject.text ?: @"";
        if ([self verifyPassword:pwd]) {
            self.lastVerifiedAt = NSDate.date.timeIntervalSinceReferenceDate;
            if (completion) completion(YES);
        } else {
            UIAlertController *err = [WXMemberUI alertControllerWithTitle:@"密码错误"
                                                                  message:@"请核对后重新输入"
                                                           preferredStyle:UIAlertControllerStyleAlert];
            [err addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:^(UIAlertAction *x) {
                if (completion) completion(NO);
            }]];
            [err addAction:[UIAlertAction actionWithTitle:@"重试" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    [self verifyStrictly:strict completion:completion];
                });
            }]];
            dispatch_async(dispatch_get_main_queue(), ^{
                UIViewController *cur = [WXUIHelper topViewController];
                if (cur) [cur presentViewController:err animated:YES completion:nil];
                else if (completion) completion(NO);
            });
        }
    }]];
    [host presentViewController:ac animated:YES completion:nil];
}

#pragma mark - 忘记密码流程

- (void)presentForgotFlowWithCompletion:(void (^)(BOOL ok))completion {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self presentForgotFlowWithCompletion:completion];
        });
        return;
    }
    UIViewController *host = [WXUIHelper topViewController];
    if (!host) { if (completion) completion(NO); return; }
    UIAlertController *menu = [WXMemberUI alertControllerWithTitle:@"找回管理密码"
                                                           message:[NSString stringWithFormat:@"密码提示：%@", [self passwordHint]]
                                                    preferredStyle:UIAlertControllerStyleAlert];
    if (self.hasSecurityQuestion) {
        [menu addAction:[UIAlertAction actionWithTitle:@"用密保问题重置" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            [self presentResetWithQuestionCompletion:completion];
        }]];
    }
    if (self.hasBackupCode) {
        [menu addAction:[UIAlertAction actionWithTitle:@"用备用码重置" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            [self presentResetWithBackupCodeCompletion:completion];
        }]];
    }
    [menu addAction:[UIAlertAction actionWithTitle:@"查看兜底方法" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        UIAlertController *tip = [WXMemberUI alertControllerWithTitle:@"兜底方法"
                                                              message:@"若密保和备用码都忘了，可在文件管理器中定位微信容器的 Library/WeChatPoints 目录，删除其中的 wxlock.plist 文件即可重置密码。\n\n（只清密码，积分与运费数据不受影响）"
                                                       preferredStyle:UIAlertControllerStyleAlert];
        [tip addAction:[UIAlertAction actionWithTitle:@"知道了" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
            if (completion) completion(NO);
        }]];
        dispatch_async(dispatch_get_main_queue(), ^{
            UIViewController *cur = [WXUIHelper topViewController];
            if (cur) [cur presentViewController:tip animated:YES completion:nil];
            else if (completion) completion(NO);
        });
    }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"返回" style:UIAlertActionStyleCancel handler:^(UIAlertAction *a) {
        if (completion) completion(NO);
    }]];
    [host presentViewController:menu animated:YES completion:nil];
}

- (void)finishResetAuthorized:(BOOL)authorized completion:(void (^)(BOOL ok))completion {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self finishResetAuthorized:authorized completion:completion];
        });
        return;
    }
    UIViewController *host = [WXUIHelper topViewController];
    if (!host) { if (completion) completion(NO); return; }
    if (!authorized) {
        UIAlertController *err = [WXMemberUI alertControllerWithTitle:@"验证失败"
                                                              message:@"答案或备用码不正确"
                                                       preferredStyle:UIAlertControllerStyleAlert];
        [err addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:^(UIAlertAction *x) {
            if (completion) completion(NO);
        }]];
        [err addAction:[UIAlertAction actionWithTitle:@"重试" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
            [self presentForgotFlowWithCompletion:completion];
        }]];
        [host presentViewController:err animated:YES completion:nil];
        return;
    }
    UIAlertController *set = [WXMemberUI alertControllerWithTitle:@"设置新密码"
                                                          message:@"验证通过，请设置新密码（至少 4 位）"
                                                   preferredStyle:UIAlertControllerStyleAlert];
    [set addTextFieldWithConfigurationHandler:^(UITextField *tf) { tf.secureTextEntry = YES; tf.placeholder = @"新密码"; }];
    [set addTextFieldWithConfigurationHandler:^(UITextField *tf) { tf.secureTextEntry = YES; tf.placeholder = @"确认新密码"; }];
    [set addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:^(UIAlertAction *a) {
        if (completion) completion(NO);
    }]];
    [set addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSString *p1 = set.textFields[0].text ?: @"";
        NSString *p2 = set.textFields[1].text ?: @"";
        if (p1.length < 4 || ![p1 isEqualToString:p2]) {
            NSString *errMsg = p1.length < 4 ? @"新密码至少需要 4 位" : @"两次输入的新密码不一致";
            UIAlertController *err = [WXMemberUI alertControllerWithTitle:@"设置失败"
                                                                  message:errMsg
                                                           preferredStyle:UIAlertControllerStyleAlert];
            [err addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:^(UIAlertAction *x) {
                if (completion) completion(NO);
            }]];
            [err addAction:[UIAlertAction actionWithTitle:@"重试" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
                [self finishResetAuthorized:YES completion:completion];
            }]];
            dispatch_async(dispatch_get_main_queue(), ^{
                UIViewController *cur = [WXUIHelper topViewController];
                if (cur) [cur presentViewController:err animated:YES completion:nil];
                else if (completion) completion(NO);
            });
            return;
        }
        BOOL ok = [self resetPassword:p1 hint:self.store[@"hint"]];
        if (completion) completion(ok);
    }]];
    [host presentViewController:set animated:YES completion:nil];
}

- (void)presentResetWithQuestionCompletion:(void (^)(BOOL ok))completion {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self presentResetWithQuestionCompletion:completion];
        });
        return;
    }
    UIViewController *host = [WXUIHelper topViewController];
    if (!host) { if (completion) completion(NO); return; }
    UIAlertController *ac = [WXMemberUI alertControllerWithTitle:@"密保验证"
                                                         message:[self securityQuestion]
                                                  preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) { tf.placeholder = @"密保答案"; }];
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:^(UIAlertAction *a) {
        if (completion) completion(NO);
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"验证" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        BOOL ok = [self verifySecurityAnswer:ac.textFields.firstObject.text ?: @""];
        [self finishResetAuthorized:ok completion:completion];
    }]];
    [host presentViewController:ac animated:YES completion:nil];
}

- (void)presentResetWithBackupCodeCompletion:(void (^)(BOOL ok))completion {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self presentResetWithBackupCodeCompletion:completion];
        });
        return;
    }
    UIViewController *host = [WXUIHelper topViewController];
    if (!host) { if (completion) completion(NO); return; }
    UIAlertController *ac = [WXMemberUI alertControllerWithTitle:@"备用码验证"
                                                         message:@"请输入你保存的 12 位备用码"
                                                  preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) { tf.placeholder = @"XXXX-XXXX-XXXX"; }];
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:^(UIAlertAction *a) {
        if (completion) completion(NO);
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"验证" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        BOOL ok = [self verifyBackupCode:ac.textFields.firstObject.text ?: @""];
        [self finishResetAuthorized:ok completion:completion];
    }]];
    [host presentViewController:ac animated:YES completion:nil];
}

@end
