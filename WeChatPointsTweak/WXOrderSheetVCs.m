#import "WXOrderSheetVCs.h"
#import "WXOrderTabView.h"
#import "WXOrderCoordinator.h"
#import "WXOrderEngine.h"
#import "WXOrderStore.h"
#import "WXSalesSlipRenderer.h"
#import "WXPointsStore.h"
#import "WXMemberUI.h"
#import "WXAppLock.h"
#import "WXSettings.h"

static void WXOrderPresent(UIViewController *host, UIViewController *page) {
    if (!host.view.window || host.presentedViewController) return;
    UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:page];
    navigation.modalPresentationStyle = UIModalPresentationPageSheet;
    [host presentViewController:navigation animated:YES completion:nil];
}

@interface WXOrderFormVC : UIViewController
@property (nonatomic, strong) UIStackView *stack;
@property (nonatomic, strong) UIScrollView *scroll;
@end

@implementation WXOrderFormVC
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.systemGroupedBackgroundColor;
    self.scroll = [UIScrollView new];
    self.scroll.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    self.stack = WXUIStack(@[], UILayoutConstraintAxisVertical, 12);
    self.scroll.translatesAutoresizingMaskIntoConstraints = self.stack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:self.scroll];
    [self.scroll addSubview:self.stack];
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    NSLayoutYAxisAnchor *bottom = safe.bottomAnchor;
    if (@available(iOS 15.0, *)) bottom = self.view.keyboardLayoutGuide.topAnchor;
    [NSLayoutConstraint activateConstraints:@[
        [self.scroll.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor], [self.scroll.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
        [self.scroll.topAnchor constraintEqualToAnchor:safe.topAnchor], [self.scroll.bottomAnchor constraintEqualToAnchor:bottom],
        [self.stack.leadingAnchor constraintEqualToAnchor:self.scroll.contentLayoutGuide.leadingAnchor constant:16],
        [self.stack.trailingAnchor constraintEqualToAnchor:self.scroll.contentLayoutGuide.trailingAnchor constant:-16],
        [self.stack.topAnchor constraintEqualToAnchor:self.scroll.contentLayoutGuide.topAnchor constant:12],
        [self.stack.bottomAnchor constraintEqualToAnchor:self.scroll.contentLayoutGuide.bottomAnchor constant:-16],
        [self.stack.widthAnchor constraintEqualToAnchor:self.scroll.frameLayoutGuide.widthAnchor constant:-32]
    ]];
}
- (void)close { [self dismissViewControllerAnimated:YES completion:nil]; }
@end

static UILabel *WXOrderParagraph(NSString *text) {
    UILabel *label = [UILabel new];
    label.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    label.adjustsFontForContentSizeCategory = YES;
    label.numberOfLines = 0;
    label.text = text;
    return label;
}

static UIButton *WXOrderAction(NSString *text, BOOL primary, void (^handler)(void)) {
    UIButton *button = WXUIAction(text, nil, primary);
    [button addAction:[UIAction actionWithHandler:^(__kindof UIAction *action) { handler(); }]
        forControlEvents:UIControlEventTouchUpInside];
    [button.heightAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
    return button;
}

static UIStackView *WXOrderToggle(NSString *text, UISwitch *toggle) {
    UILabel *label = WXOrderParagraph(text);
    toggle.accessibilityLabel = text;
    [toggle setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    UIStackView *row = WXUIStack(@[label,toggle], UILayoutConstraintAxisHorizontal, 10);
    row.alignment = UIStackViewAlignmentCenter;
    return row;
}

static UIBarButtonItem *WXOrderCloseItem(id target, SEL action) {
    return [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemClose target:target action:action];
}

@interface WXOrderListVC : UITableViewController
@property (nonatomic, copy) NSString *customer;
@property (nonatomic, copy) NSString *status;
@property (nonatomic, copy) NSArray<NSDictionary *> *entries;
@property (nonatomic) BOOL catalogMode;
@property (nonatomic, copy) void (^selectProduct)(NSDictionary *);
@property (nonatomic, copy) NSString *(^activeChat)(void);
@property (nonatomic, copy) void (^notice)(NSString *);
@property (nonatomic, copy) void (^changed)(void);
@end

@interface WXOrderParamsVC : WXOrderFormVC
@property (nonatomic) BOOL opening;
@property (nonatomic) BOOL askedInitially;
@property (nonatomic, strong) NSDictionary<NSString *, UITextField *> *fields;
@property (nonatomic, strong) NSDictionary<NSString *, UISwitch *> *switches;
@property (nonatomic, strong) id backgroundObserver;
@end

@implementation WXOrderParamsVC

- (void)dealloc {
    if (_backgroundObserver) [NSNotificationCenter.defaultCenter removeObserver:_backgroundObserver];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"订单参数设置";
    self.scroll.accessibilityIdentifier = @"sales-order-locked-settings";
    self.scroll.hidden = YES;
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"验证"
        style:UIBarButtonItemStylePlain target:self action:@selector(unlock)];
    __weak typeof(self) weakSelf = self;
    self.backgroundObserver = [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationWillResignActiveNotification
        object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) { weakSelf.scroll.hidden = YES; }];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (!self.askedInitially) {
        self.askedInitially = YES;
        [self unlock];
    }
}
- (void)unlock {
    if (self.opening) return;
    if (!WXAppLock.shared.isPasswordSet) {
        [WXOrderSheetVCs showError:@"请先在数据与安全中设置管理密码。" from:self];
        return;
    }
    self.opening = YES;
    [WXAppLock.shared verifyOrderAction:^(BOOL allowed) {
        self.opening = NO;
        if (!allowed) return;
        if (!self.fields) [self buildSettings];
        self.scroll.hidden = NO;
    }];
}

- (void)buildSettings {
    NSDictionary *params = [WXOrderStore parameters];
    NSMutableDictionary *fields = [NSMutableDictionary dictionary];
    NSArray *labels = @[@"公司抬头",@"印章文字",@"底部条款"];
    NSArray *keys = @[@"company_name",@"stamp_text",@"footer_notice"];
    for (NSUInteger i = 0; i < keys.count; i++) {
        UITextField *entry = [WXMemberUI styledTextFieldWithPlaceholder:labels[i]];
        entry.text = params[keys[i]];
        [entry.heightAnchor constraintGreaterThanOrEqualToConstant:46].active = YES;
        [self.stack addArrangedSubview:WXOrderParagraph(labels[i])];
        [self.stack addArrangedSubview:entry];
        fields[keys[i]] = entry;
    }
    self.fields = fields;
    NSMutableDictionary *switches = [NSMutableDictionary dictionary];
    labels = @[@"微信绿印章",@"显示单价与金额",@"显示运费抵扣",@"显示赠分",@"显示人民币大写"];
    keys = @[@"stamp_color",@"show_unit_price",@"show_shipping_subsidy",@"show_points",@"show_rmb_uppercase"];
    for (NSUInteger i = 0; i < keys.count; i++) {
        UISwitch *toggle = [UISwitch new];
        toggle.on = i ? [params[keys[i]] boolValue] : [params[keys[i]] isEqual:@"wechat_green"];
        [self.stack addArrangedSubview:WXOrderToggle(labels[i], toggle)];
        switches[keys[i]] = toggle;
    }
    self.switches = switches;
    __weak typeof(self) weakSelf = self;
    [self.stack addArrangedSubview:WXOrderAction(@"保存参数", YES, ^{ [weakSelf save]; })];
}

- (void)save {
    [self.view endEditing:YES];
    if (WXSettings.shared.testMode) { [WXOrderSheetVCs showError:@"测试模式不会写入订单参数。" from:self]; return; }
    [WXAppLock.shared verifyOrderAction:^(BOOL authorized) {
        if (!authorized) return;
        NSMutableDictionary *params = [NSMutableDictionary dictionary];
        for (NSString *key in self.fields) params[key] = self.fields[key].text ?: @"";
        for (NSString *key in self.switches) params[key] = [key isEqual:@"stamp_color"] ?
            (self.switches[key].on ? @"wechat_green" : @"red") : @(self.switches[key].on);
        NSError *error = nil;
        if (![WXOrderStore saveParameters:params error:&error])
            [WXOrderSheetVCs showError:error.localizedDescription from:self];
        else [self.navigationController popViewControllerAnimated:YES];
    }];
}
@end

@implementation WXOrderListVC

- (void)viewDidLoad {
    [super viewDidLoad];
    self.tableView.accessibilityIdentifier = @"sales-order-list";
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    if (self.navigationController.viewControllers.firstObject == self && self.navigationController.presentingViewController) {
        self.navigationItem.rightBarButtonItem = WXOrderCloseItem(self,@selector(close));
    }
}
- (void)close { [self dismissViewControllerAnimated:YES completion:nil]; }

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self reload];
}

- (void)reload {
    self.entries = self.catalogMode ? [WXOrderStore productsIncludingDisabled:self.selectProduct == nil] :
        [WXOrderStore ordersForCustomer:self.customer status:self.status];
    [self.tableView reloadData];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return MAX(1,self.entries.count);
}

- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    cell.textLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    cell.detailTextLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    cell.textLabel.adjustsFontForContentSizeCategory = cell.detailTextLabel.adjustsFontForContentSizeCategory = YES;
    cell.textLabel.numberOfLines = cell.detailTextLabel.numberOfLines = 0;
    if (!self.entries.count) {
        cell.textLabel.text = self.catalogMode ? @"暂无常用产品" : @"暂无符合条件的订单";
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        return cell;
    }
    NSDictionary *entry = self.entries[path.row];
    if (self.catalogMode) {
        cell.textLabel.text = entry[@"name"];
        cell.detailTextLabel.text = [NSString stringWithFormat:@"¥%@/米%@", entry[@"price"], [entry[@"disabled"] boolValue] ? @" · 已停用" : @""];
    } else {
        NSDictionary *status = @{@"pending":@"待确认",@"confirmed":@"已成单",@"returned":@"已退货"};
        NSDictionary *first = [entry[@"items_json"] firstObject];
        cell.textLabel.text = first[@"product_name"];
        cell.detailTextLabel.text = [NSString stringWithFormat:@"%@ · %@米 · ¥%@\n%@",
            status[entry[@"status"]], entry[@"total_meterage"], entry[@"payable_amount"], entry[@"order_id"]];
    }
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return cell;
}

- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)path {
    [table deselectRowAtIndexPath:path animated:YES];
    if (path.row >= self.entries.count) return;
    NSDictionary *entry = self.entries[path.row];
    if (self.selectProduct) {
        [self dismissViewControllerAnimated:YES completion:^{ self.selectProduct(entry); }];
    } else if (self.catalogMode) {
        [self editProduct:entry];
    } else if ([self.status isEqual:@"pending"]) {
        [self confirm:entry];
    } else if ([self.status isEqual:@"confirmed"]) {
        [self beginReturn:entry];
    } else {
        [self showActions:entry];
    }
}

- (void)editProduct:(NSDictionary *)product {
    if (!WXAppLock.shared.isPasswordSet) {
        [WXOrderSheetVCs showError:@"请先在数据与安全中设置管理密码。" from:self];
        return;
    }
    [WXAppLock.shared verifyOrderAction:^(BOOL authorized) {
        if (!authorized) return;
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:product[@"name"]
            message:@"修改默认单价只影响后续订单。" preferredStyle:UIAlertControllerStyleAlert];
        [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
            field.placeholder = @"默认单价/米"; field.text = product[@"price"]; field.keyboardType = UIKeyboardTypeDecimalPad;
        }];
        BOOL disabled = [product[@"disabled"] boolValue];
        [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [alert addAction:[UIAlertAction actionWithTitle:@"保存价格" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            [self saveProduct:product price:alert.textFields.firstObject.text disabled:disabled];
        }]];
        [alert addAction:[UIAlertAction actionWithTitle:disabled ? @"恢复使用" : @"停用"
            style:disabled ? UIAlertActionStyleDefault : UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
            [self saveProduct:product price:product[@"price"] disabled:!disabled];
        }]];
        [self presentViewController:alert animated:YES completion:nil];
    }];
}

- (void)saveProduct:(NSDictionary *)product price:(NSString *)price disabled:(BOOL)disabled {
    dispatch_async(dispatch_get_main_queue(), ^{
        [WXAppLock.shared verifyOrderAction:^(BOOL authorized) {
            if (!authorized) return;
            if (WXSettings.shared.testMode) { [WXOrderSheetVCs showError:@"测试模式不会修改常用产品。" from:self]; return; }
            NSError *error = nil;
            if ([WXOrderStore updateProduct:product[@"name"] price:price disabled:disabled error:&error]) [self reload];
            else [WXOrderSheetVCs showError:error.localizedDescription from:self];
        }];
    });
}

- (void)confirm:(NSDictionary *)order {
    if (!self.activeChat || !self.activeChat().length) {
        [WXOrderSheetVCs showError:@"当前聊天与订单客户不匹配。" from:self];
        return;
    }
    WXOrderFormVC *form = [WXOrderFormVC new];
    form.title = @"确认成单";
    [form loadViewIfNeeded];
    [form.stack addArrangedSubview:WXOrderParagraph([WXOrderEngine confirmationTextForOrder:order
        customerName:order[@"customer_name"] params:[WXOrderStore parameters]])];
    UISwitch *acknowledge = [UISwitch new], *notify = [UISwitch new];
    [form.stack addArrangedSubview:WXOrderToggle(@"已看到客户回复确认", acknowledge)];
    UITextField *reply = [WXMemberUI styledTextFieldWithPlaceholder:@"客户回复原话摘要（必填）"];
    [reply.heightAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
    [form.stack addArrangedSubview:reply];
    [form.stack addArrangedSubview:WXOrderToggle(@"成单后自动填入到账通知到输入框", notify)];
    __weak typeof(self) weakSelf = self;
    __weak WXOrderFormVC *weakForm = form;
    __block BOOL committed = NO;
    [form.stack addArrangedSubview:WXOrderAction(@"确认成单", YES, ^{
        if (committed) return;
        WXOrderListVC *list = weakSelf;
        NSString *active = list.activeChat ? list.activeChat() : nil;
        NSError *error = nil;
        NSDictionary *result = [WXOrderCoordinator confirmOrder:order currentChat:active ?: @"" acknowledged:acknowledge.on
            reply:reply.text error:&error];
        if (!result) { [WXOrderSheetVCs showError:error.localizedDescription from:weakForm]; return; }
        committed = YES;
        [list dismissViewControllerAnimated:YES completion:^{
            if (list.changed) list.changed();
            if (notify.on && list.notice && list.activeChat && list.activeChat().length) {
                NSString *notice = [NSString stringWithFormat:@"订单已确认，采购 %@ 米，本单计入 %@ 分。",
                    result[@"total_meterage"], result[@"points_awarded"]];
                list.notice(notice);
            }
        }];
    })];
    [self.navigationController pushViewController:form animated:YES];
}

- (void)beginReturn:(NSDictionary *)order {
    NSDictionary *preview = [WXOrderCoordinator returnPreview:order];
    if (!preview) { [WXOrderSheetVCs showError:@"无法核对订单或原运费抵扣，请刷新后再试。" from:self]; return; }
    BOOL debt = [preview[@"deduct"] integerValue] > 0 && [preview[@"after"] integerValue] < 0;
    NSString *message = [NSString stringWithFormat:@"当前积分余额 %@ 分\n本次扣回 %@ 分\n退货后余额 %@ 分\n待冲抵欠分 %@ 分\n可退回运费抵扣 ¥%@",
        preview[@"balance"],preview[@"deduct"],preview[@"after"],preview[@"debt"],
        [WXOrderEngine decimalStringFromCents:[preview[@"freight"] integerValue]]];
    WXOrderFormVC *form = [WXOrderFormVC new];
    form.title = debt ? @"确认退货并记欠分" : @"确认整单退货";
    [form loadViewIfNeeded];
    [form.stack addArrangedSubview:WXOrderParagraph(message)];
    UISwitch *ack = [UISwitch new];
    if (debt) [form.stack addArrangedSubview:WXOrderToggle(@"我已核对以上数字并确认记入待冲抵欠分",ack)];
    UITextField *reason = [WXMemberUI styledTextFieldWithPlaceholder:@"退货原因（选填，仅本地记录）"];
    [reason.heightAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
    [form.stack addArrangedSubview:reason];
    __weak typeof(self) weakSelf = self;
    __weak WXOrderFormVC *weakForm = form;
    [form.stack addArrangedSubview:WXOrderAction(@"确认整单退货",YES,^{
        if (debt && !ack.on) { [WXOrderSheetVCs showError:@"请勾选已核对欠分数字。" from:weakForm]; return; }
        NSError *error = nil;
        if ([WXOrderCoordinator returnOrder:order reason:reason.text acceptedPreview:preview error:&error]) {
            if (weakSelf.changed) weakSelf.changed();
            [weakSelf.navigationController popViewControllerAnimated:YES];
        } else [WXOrderSheetVCs showError:error.localizedDescription from:weakForm];
    })];
    [self.navigationController pushViewController:form animated:YES];
}

- (void)showActions:(NSDictionary *)order {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"历史订单" message:nil preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"查看或补发确认单" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        dispatch_async(dispatch_get_main_queue(), ^{ [WXOrderSheetVCs presentSlip:order from:self]; });
    }]];
    if ([order[@"status"] isEqual:@"confirmed"]) {
        [alert addAction:[UIAlertAction actionWithTitle:@"已成单改单" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            dispatch_async(dispatch_get_main_queue(), ^{ [self startEdit:order]; });
        }]];
        [alert addAction:[UIAlertAction actionWithTitle:@"整单退货" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) { [self beginReturn:order]; }]];
    }
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)startEdit:(NSDictionary *)order {
    if (!WXAppLock.shared.isPasswordSet) { [WXOrderSheetVCs showError:@"请先在数据与安全中设置管理密码。" from:self]; return; }
    [WXAppLock.shared verifyOrderAction:^(BOOL allowed) {
        if (!allowed) return;
        WXOrderFormVC *form = [WXOrderFormVC new];
        form.title = @"已成单改单";
        [form loadViewIfNeeded];
        WXOrderTabView *editor = [[WXOrderTabView alloc] initWithHost:form customer:order[@"wxid"] name:order[@"customer_name"]];
        [editor editExistingOrder:order];
        [form.stack addArrangedSubview:editor];
        [self.navigationController pushViewController:form animated:YES];
    }];
}
@end

@implementation WXOrderSheetVCs

+ (void)showError:(NSString *)message from:(UIViewController *)host {
    if (!host.view.window || host.presentedViewController) return;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"订单提示"
        message:message.length ? message : @"操作未完成，请重试。" preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"知道了" style:UIAlertActionStyleCancel handler:nil]];
    [host presentViewController:alert animated:YES completion:nil];
}

+ (void)presentSlip:(NSDictionary *)order from:(UIViewController *)host {
    WXOrderFormVC *form = [WXOrderFormVC new];
    form.title = @"销货确认单";
    form.navigationItem.rightBarButtonItem = WXOrderCloseItem(form,@selector(close));
    [form loadViewIfNeeded];
    NSDictionary *params = [WXOrderStore parameters];
    NSString *customer = order[@"customer_name"] ?: @"";
    NSString *plain = [WXOrderEngine confirmationTextForOrder:order customerName:customer params:params];
    [form.stack addArrangedSubview:WXOrderAction(@"复制客户核对文字", NO, ^{ UIPasteboard.generalPasteboard.string = plain; })];
    [form.stack addArrangedSubview:WXOrderAction(@"复制仓库细码清单", NO, ^{
        NSString *text = [WXOrderEngine warehouseChecklistForOrders:@[order] dayText:@"" shippedCount:0
            customerNameMap:@{order[@"wxid"]:customer} params:params copiedAt:NSDate.date];
        UIPasteboard.generalPasteboard.string = text;
    })];
    UILabel *status = WXOrderParagraph(@"正在生成高清确认单…");
    [form.stack addArrangedSubview:status];
    WXOrderPresent(host, form);
    __weak WXOrderFormVC *weakForm = form;
    [WXSalesSlipRenderer renderAsyncForOrder:order customerName:customer customerLevel:@"" params:params
        completion:^(WXSalesSlipRenderResult *result) {
        WXOrderFormVC *page = weakForm;
        if (!page.view.window) return;
        if (!result.image || result.clipOverflowCount) {
            status.text = @"当前单据无法完整生成图片，可复制上方核对文字。";
            [page.stack addArrangedSubview:WXOrderParagraph(plain)];
            return;
        }
        [status removeFromSuperview];
        UIImageView *image = [[UIImageView alloc] initWithImage:result.image];
        image.contentMode = UIViewContentModeScaleAspectFit;
        image.isAccessibilityElement = YES;
        image.accessibilityLabel = @"销货确认单图片";
        [image.heightAnchor constraintEqualToAnchor:image.widthAnchor multiplier:(CGFloat)result.pixelHeight / result.pixelWidth].active = YES;
        NSData *png = result.pngData;
        if (png) [page.stack addArrangedSubview:WXOrderAction(@"复制高清 PNG", YES, ^{
            [UIPasteboard.generalPasteboard setData:png forPasteboardType:@"public.png"];
        })];
        [page.stack addArrangedSubview:image];
        UILabel *text = WXOrderParagraph(plain);
        text.hidden = YES;
        [page.stack addArrangedSubview:WXOrderAction(@"切换图片 / 文字",NO, ^{ image.hidden = !image.hidden; text.hidden = !image.hidden; })];
        [page.stack addArrangedSubview:text];
    }];
}

+ (WXOrderListVC *)list:(NSString *)title customer:(NSString *)customer status:(NSString *)status {
    WXOrderListVC *list = [[WXOrderListVC alloc] initWithStyle:UITableViewStyleInsetGrouped];
    list.title = title;
    list.customer = customer;
    list.status = status;
    return list;
}
+ (void)presentPendingForCustomer:(NSString *)customer from:(UIViewController *)host activeChat:(NSString *(^)(void))activeChat
    notice:(void (^)(NSString *))notice changed:(void (^)(void))changed {
    WXOrderListVC *list = [self list:@"待确认订单" customer:customer status:@"pending"];
    list.activeChat = activeChat; list.notice = notice; list.changed = changed;
    list.navigationItem.rightBarButtonItem = WXOrderCloseItem(list,@selector(close));
    WXOrderPresent(host,list);
}
+ (void)presentReturnsForCustomer:(NSString *)customer from:(UIViewController *)host changed:(void (^)(void))changed {
    WXOrderListVC *list = [self list:@"选择近期订单退货" customer:customer status:@"confirmed"];
    list.changed = changed;
    list.navigationItem.rightBarButtonItem = WXOrderCloseItem(list,@selector(close));
    WXOrderPresent(host,list);
}
+ (UIViewController *)historyForCustomer:(NSString *)customer {
    return [self list:@"历史订单" customer:customer status:nil];
}
+ (UIViewController *)catalog {
    WXOrderListVC *list = [self list:@"常用产品库" customer:nil status:nil];
    list.catalogMode = YES;
    return list;
}
+ (void)presentProductPickerFrom:(UIViewController *)host selected:(void (^)(NSDictionary *))select {
    WXOrderListVC *list = (WXOrderListVC *)[self catalog];
    list.selectProduct = select;
    list.navigationItem.rightBarButtonItem = WXOrderCloseItem(list,@selector(close));
    WXOrderPresent(host,list);
}
+ (UIViewController *)parameters { return [WXOrderParamsVC new]; }
@end
