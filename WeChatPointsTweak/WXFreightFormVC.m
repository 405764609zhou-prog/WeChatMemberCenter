#import "WXFreightFormVC.h"
#import "WXFreightStore.h"
#import "WXMemberUI.h"

@interface WXFreightFormVC ()
@property (nonatomic, strong) UITextField *amount;
@property (nonatomic, strong) UITextField *note;
@property (nonatomic, strong) UILabel *estimate;
@end

@interface WXFreightExpiryVC ()
@property (nonatomic, strong) UIDatePicker *picker;
@end

@implementation WXFreightExpiryVC
- (void)viewDidLoad {
    [super viewDidLoad];
    WXUIStylePage(self);
    self.title = @"自定义到期日期";
    self.picker = [UIDatePicker new];
    self.picker.datePickerMode = UIDatePickerModeDate;
    self.picker.preferredDatePickerStyle = UIDatePickerStyleInline;
    self.picker.locale = [NSLocale localeWithLocaleIdentifier:@"zh_CN"];
    NSCalendar *calendar = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
    calendar.timeZone = [NSTimeZone timeZoneWithName:@"Asia/Shanghai"];
    self.picker.calendar = calendar;
    self.picker.timeZone = calendar.timeZone;
    NSDate *today = [calendar startOfDayForDate:NSDate.date];
    self.picker.minimumDate = today;
    id existing = [NSUserDefaults.standardUserDefaults objectForKey:@"WXFreightDefaultCustomDay"];
    if ([existing isKindOfClass:NSDate.class] && [existing compare:today] != NSOrderedAscending) self.picker.date = existing;
    UIButton *save = WXUIAction(@"保存到期日期", @"checkmark", YES);
    [save addTarget:self action:@selector(save) forControlEvents:UIControlEventTouchUpInside];
    UILabel *tip = WXUILabel(@"所选日期当天可用，到期设置用于新发放和手动退回的补贴。",
        UIFontTextStyleFootnote, UIColor.secondaryLabelColor);
    WXUIInstallForm(self, WXUIStack(@[WXUICardWithContent(self.picker, nil, 8), tip, save],
        UILayoutConstraintAxisVertical, 12));
}

- (void)save {
    NSDate *now = NSDate.date;
    NSDate *end = [WXFreightStore expirationFromDate:now preset:@"custom" customDay:self.picker.date];
    if (!end || [end compare:now] != NSOrderedDescending) {
        UIAlertController *alert = [WXMemberUI alertControllerWithTitle:@"日期无效"
            message:@"请选择今天或之后的日期。" preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"返回" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }
    if (self.saveDay) self.saveDay(self.picker.date);
    [self.navigationController popViewControllerAnimated:YES];
}
@end

@implementation WXFreightFormVC
- (void)viewDidLoad {
    [super viewDidLoad];
    WXUIStylePage(self);
    UILabel *scope = WXUILabel(self.scopeText, UIFontTextStyleHeadline, UIColor.whiteColor);
    NSMutableArray *intro = [NSMutableArray arrayWithObject:scope];
    if (self.balanceText.length) {
        [intro addObject:WXUILabel(self.balanceText, UIFontTextStyleTitle2, UIColor.whiteColor)];
    }
    UIView *hero = WXUICardWithContent(WXUIStack(intro, UILayoutConstraintAxisVertical, 8), WXUIDeepGreen(), 16);

    self.amount = [self fieldWithLabel:self.batchCount ? @"每位客户操作金额" : @"操作金额"];
    self.amount.accessibilityIdentifier = @"freight-form-amount";
    self.amount.keyboardType = UIKeyboardTypeDecimalPad;
    self.amount.placeholder = @"0.00";
    [self.amount addTarget:self action:@selector(updatePreview) forControlEvents:UIControlEventEditingChanged];
    self.note = [self fieldWithLabel:@"操作备注"];
    self.note.placeholder = @"选填";
    UIStackView *fields = WXUIStack(@[
        WXUILabel(self.batchCount ? @"每位客户金额（元）" : @"操作金额（元）", UIFontTextStyleHeadline, nil),
        self.amount,
        WXUILabel(@"操作备注", UIFontTextStyleHeadline, nil),
        self.note
    ], UILayoutConstraintAxisVertical, 8);
    if (self.expiryText.length) {
        [fields addArrangedSubview:WXUILabel(@"有效期限", UIFontTextStyleHeadline, nil)];
        [fields addArrangedSubview:WXUILabel(self.expiryText, UIFontTextStyleSubheadline, UIColor.secondaryLabelColor)];
    }
    UIStackView *content = WXUIStack(@[hero, WXUICardWithContent(fields, nil, 14)], UILayoutConstraintAxisVertical, 14);
    if (self.batchCount) {
        self.estimate = WXUILabel(nil, UIFontTextStyleTitle3, WXUIAccent());
        self.estimate.accessibilityIdentifier = @"freight-batch-estimate";
        UIView *preview = WXUICardWithContent(WXUIStack(@[
            WXUILabel(@"执行预览", UIFontTextStyleHeadline, nil), self.estimate
        ], UILayoutConstraintAxisVertical, 6), WXUIAccentSurface(), 14);
        [content addArrangedSubview:preview];
    }
    UIButton *button = WXUIAction(self.actionTitle, @"checkmark", YES);
    button.accessibilityIdentifier = @"freight-form-submit";
    [button addTarget:self action:@selector(submitForm) forControlEvents:UIControlEventTouchUpInside];
    [content addArrangedSubview:button];
    WXUIInstallForm(self, content);
    [self updatePreview];
}

- (UITextField *)fieldWithLabel:(NSString *)label {
    UITextField *field = [UITextField new];
    field.borderStyle = UITextBorderStyleRoundedRect;
    field.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    field.adjustsFontForContentSizeCategory = YES;
    field.accessibilityLabel = label;
    [field.heightAnchor constraintGreaterThanOrEqualToConstant:WXUIMinimumTarget].active = YES;
    return field;
}

- (void)updatePreview {
    NSInteger cents = [WXFreightStore centsFromAmount:self.amount.text];
    BOOL valid = cents > 0 && self.batchCount <= (NSUInteger)(NSIntegerMax / cents);
    NSString *total = valid ? [NSString stringWithFormat:@"预计发放 %@ 元",
        [WXFreightStore amountFromCents:cents * (NSInteger)self.batchCount]] : @"填写金额后计算总额";
    self.estimate.text = [NSString stringWithFormat:@"%lu 位客户\n%@", (unsigned long)self.batchCount, total];
}

- (void)submitForm {
    NSInteger cents = [WXFreightStore centsFromAmount:self.amount.text];
    if (cents <= 0 || self.batchCount > (NSUInteger)(NSIntegerMax / cents)) {
        [self showMessage:@"金额无效" detail:@"请输入大于零的金额，最多两位小数。"];
        return;
    }
    [self.view endEditing:YES];
    if (self.submit) self.submit(self, cents, self.note.text ?: @"");
}

- (void)showMessage:(NSString *)title detail:(NSString *)detail {
    UIAlertController *alert = [WXMemberUI alertControllerWithTitle:title message:detail preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"返回" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}
@end
