//
//  WXMeEntry.m
//  WeChatPoints
//
//  实现思路：
//  1. 找到微信「我」页面控制器类（候选列表，版本相关）。
//  2. hook 它的 tableView:numberOfRowsInSection: 和 tableView:cellForRowAtIndexPath:，
//     在最后一个 section 追加一行「会员管理」。
//  3. hook tableView:didSelectRowAtIndexPath:，点击我们的行时打开设置面板。
//  4. 全部用 class_addMethod + method_setImplementation 的方式，尽量不影响原类其它逻辑；
//     每个 hook 都用 @try 保护，取不到就完全走原实现。
//
//  由于微信内部类名/方法名随版本变化，若未命中，仍可用 #设置 指令进入后台。
//

#import "WXMeEntry.h"
#import "WXConfig.h"
#import "WXSettings.h"
#import "WXAppLock.h"
#import "WXSettingsVC.h"
#import "WXUIHelper.h"
#import <UIKit/UIKit.h>
#import <objc/runtime.h>

#pragma mark - 原始 IMP

static IMP gOrigNumberOfRows = NULL;   // tableView:numberOfRowsInSection:
static IMP gOrigCellForRow   = NULL;   // tableView:cellForRowAtIndexPath:
static IMP gOrigDidSelect    = NULL;   // tableView:didSelectRowAtIndexPath:
static BOOL gMeHooked        = NO;
static Class gMeClass        = Nil;

// 是否往「我」页面插入入口（可在后台关闭）。默认开。
static BOOL WXMeEntryEnabled(void) {
    return YES;
}

#pragma mark - 目标类判定

static BOOL WXIsMeVC(id obj) {
    if (!obj || !gMeClass) return NO;
    return [obj isKindOfClass:gMeClass];
}

/// 取 tableView 的 section 数（安全调原实现或协议默认 1）
static NSInteger WXSectionCount(id self, SEL cmd, UITableView *tv) {
    NSInteger n = 1;
    @try {
        SEL sels = NSSelectorFromString(@"numberOfSectionsInTableView:");
        if ([self respondsToSelector:sels]) {
            // 用 NSInvocation 正确取回 NSInteger 返回值（performSelector 不适合标量返回）
            NSMethodSignature *sig = [self methodSignatureForSelector:sels];
            if (sig) {
                NSInvocation *inv = [NSInvocation invocationWithMethodSignature:sig];
                [inv setSelector:sels];
                [inv setTarget:self];
                [inv setArgument:&tv atIndex:2];
                [inv invoke];
                [inv getReturnValue:&n];
            }
        }
    } @catch (NSException *e) { n = 1; }
    return n > 0 ? n : 1;
}

#pragma mark - Hook 函数

static NSInteger WXMe_numberOfRows(id self, SEL _cmd, UITableView *tv, NSInteger section) {
    NSInteger orig = 0;
    @try {
        if (gOrigNumberOfRows) {
            orig = ((NSInteger (*)(id, SEL, id, NSInteger))gOrigNumberOfRows)(self, _cmd, tv, section);
        }
    } @catch (NSException *e) { orig = 0; }
    if (!WXMeEntryEnabled() || !WXIsMeVC(self)) return orig;

    NSInteger sections = WXSectionCount(self, _cmd, tv);
    // 在最后一个 section 追加一行
    if (section == sections - 1) return orig + 1;
    return orig;
}

static UITableViewCell *WXMe_cellForRow(id self, SEL _cmd, UITableView *tv, NSIndexPath *ip) {
    @try {
        if (WXMeEntryEnabled() && WXIsMeVC(self) && gOrigNumberOfRows) {
            NSInteger sections = WXSectionCount(self, _cmd, tv);
            NSInteger origRows = ((NSInteger (*)(id, SEL, id, NSInteger))gOrigNumberOfRows)(
                self, NSSelectorFromString(@"tableView:numberOfRowsInSection:"), tv, ip.section);
            if (ip.section == sections - 1 && ip.row == origRows) {
                static NSString *cid = @"WXMeEntryCell";
                UITableViewCell *cell = [tv dequeueReusableCellWithIdentifier:cid];
                if (!cell) {
                    cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault
                                                  reuseIdentifier:cid];
                }
                cell.textLabel.text = @"会员管理 · 积分后台";
                cell.textLabel.textColor = [UIColor systemBlueColor];
                cell.imageView.image = nil;
                cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
                cell.selectionStyle = UITableViewCellSelectionStyleDefault;
                return cell;
            }
        }
    } @catch (NSException *e) {
        NSLog(@"[WeChatPoints] me cell exception: %@", e.reason);
    }
    if (gOrigCellForRow) {
        return ((UITableViewCell * (*)(id, SEL, id, id))gOrigCellForRow)(self, _cmd, tv, ip);
    }
    return nil;
}

static void WXMe_didSelect(id self, SEL _cmd, UITableView *tv, NSIndexPath *ip) {
    @try {
        if (WXMeEntryEnabled() && WXIsMeVC(self) && gOrigNumberOfRows) {
            NSInteger sections = WXSectionCount(self, _cmd, tv);
            NSInteger origRows = ((NSInteger (*)(id, SEL, id, NSInteger))gOrigNumberOfRows)(
                self, NSSelectorFromString(@"tableView:numberOfRowsInSection:"), tv, ip.section);
            if (ip.section == sections - 1 && ip.row == origRows) {
                [tv deselectRowAtIndexPath:ip animated:YES];
                [WXMeEntry openPanelFrom:self];
                return;   // 不调用原实现，避免微信跳到别的页面
            }
        }
    } @catch (NSException *e) {
        NSLog(@"[WeChatPoints] me select exception: %@", e.reason);
    }
    if (gOrigDidSelect) {
        ((void (*)(id, SEL, id, id))gOrigDidSelect)(self, _cmd, tv, ip);
    }
}

#pragma mark - 安装

static BOOL WXAddOrReplaceMethod(Class cls, SEL sel, IMP imp, BOOL *wasAdded) {
    Method m = class_getInstanceMethod(cls, sel);
    const char *enc = m ? method_getTypeEncoding(m) : "v@:";
    BOOL added = class_addMethod(cls, sel, imp, enc);
    if (wasAdded) *wasAdded = added;
    if (!added && m) method_setImplementation(m, imp);
    return added || (m != NULL);
}

@implementation WXMeEntry

+ (void)installHooks {
    if (gMeHooked) return;

    for (NSString *cn in kWXMeViewControllers) {
        Class c = NSClassFromString(cn);
        if (!c) continue;

        SEL selRows = NSSelectorFromString(@"tableView:numberOfRowsInSection:");
        SEL selCell = NSSelectorFromString(@"tableView:cellForRowAtIndexPath:");
        SEL selSel  = NSSelectorFromString(@"tableView:didSelectRowAtIndexPath:");
        Method mRows = class_getInstanceMethod(c, selRows);

        if (!mRows) continue;   // 这个类没有表格数据源方法，换下一个候选

        // 记录原 IMP（用于透传）
        gOrigNumberOfRows = method_getImplementation(mRows);
        Method mCell = class_getInstanceMethod(c, selCell);
        gOrigCellForRow = mCell ? method_getImplementation(mCell) : NULL;
        Method mSel = class_getInstanceMethod(c, selSel);
        gOrigDidSelect = mSel ? method_getImplementation(mSel) : NULL;

        // 给类添加/替换我们的实现。若为继承方法，class_addMethod 会新增本类实现，
        // 不影响父类；若本类已有实现，则 method_setImplementation 覆盖。
        WXAddOrReplaceMethod(c, selRows, (IMP)WXMe_numberOfRows, NULL);
        if (mCell) WXAddOrReplaceMethod(c, selCell, (IMP)WXMe_cellForRow, NULL);
        if (mSel)  WXAddOrReplaceMethod(c, selSel,  (IMP)WXMe_didSelect, NULL);

        gMeClass = c;
        gMeHooked = YES;
        NSLog(@"[WeChatPoints] hooked ME page: %@ (rows/cell/select)", cn);
        break;
    }

    if (!gMeHooked) {
        NSLog(@"[WeChatPoints] ME page class not matched; use #设置 as fallback entry");
    }
}

+ (BOOL)isInstalled {
    return gMeHooked;
}

+ (void)openPanelFrom:(id)vc {
    UIViewController *host = (UIViewController *)vc;
    if (![host isKindOfClass:[UIViewController class]]) {
        host = [WXUIHelper topViewController];
    }
    if (!host) return;

    // 进入后台是否要密码：按后台勾选项决定
    BOOL needPwd = [[WXSettings shared] isActionProtected:@"enterPanel"];
    if (needPwd) {
        [[WXAppLock shared] verifyWithCompletion:^(BOOL ok) {
            if (ok) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    [WXSettingsVC presentFrom:host];
                });
            }
        }];
    } else {
        dispatch_async(dispatch_get_main_queue(), ^{
            [WXSettingsVC presentFrom:host];
        });
    }
}

@end
