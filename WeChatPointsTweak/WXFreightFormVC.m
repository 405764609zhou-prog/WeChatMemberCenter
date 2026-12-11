#import "WXFreightFormVC.h"
#import "WXFreightStore.h"
#import "WXMemberUI.h"

@interface WXFreightFormVC ()
@property (nonatomic, strong) UITextField *amount;
@property (nonatomic, strong) UITextField *note;
@property (nonatomic, strong) UILabel *estimate;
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
