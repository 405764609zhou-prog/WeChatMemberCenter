#import "WXOrderSheetVCs.h"
#import "WXOrderTabView.h"
#import "WXOrderCoordinator.h"
#import "WXOrderEngine.h"
#import "WXOrderStore.h"
#import "WXSalesSlipRenderer.h"
#import "WXSalesSlipTemplates.h"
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

static void WXOrderSheetAttachYuanLeftView(UITextField *field) {
    UILabel *prefix = [UILabel new];
    prefix.text = @" ¥ ";
    prefix.font = field.font ?: [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    prefix.textColor = UIColor.labelColor;
    [prefix sizeToFit];
    field.leftView = prefix;
    field.leftViewMode = UITextFieldViewModeAlways;
}

@interface WXOrderListVC : UITableViewController
@property (nonatomic, copy) NSString *customer;
@property (nonatomic, copy) NSString *status;
@property (nonatomic, copy) NSArray<NSDictionary *> *entries;
@property (nonatomic) BOOL catalogMode;
@property (nonatomic, copy) void (^selectProduct)(NSDictionary *);
@property (nonatomic, copy) NSString *lockedChat;
@property (nonatomic, copy) void (^revise)(NSDictionary *);
- (void)showPendingActions:(NSDictionary *)order;
- (void)showImportProducts;
@property (nonatomic, copy) void (^notice)(NSString *);
@property (nonatomic, copy) void (^changed)(void);
@end

@interface WXOrderTemplateLibraryVC : UITableViewController
@end

@interface WXOrderPreviewVC : WXOrderFormVC
@property (nonatomic, copy) NSDictionary *order;
@property (nonatomic, copy) NSDictionary *replacing;
@property (nonatomic, copy) void (^saved)(void);
@property (nonatomic) BOOL allowsSave;
@property (nonatomic, copy) NSDictionary *base;
@property (nonatomic, copy) NSDictionary *design;
@property (nonatomic, strong) UISwitch *hidePrices;
@property (nonatomic, strong) UIImageView *slip;
@property (nonatomic, strong) UIStackView *extraPages;
@property (nonatomic, strong) UILabel *renderStatus;
@property (nonatomic, strong) UIButton *primary;
@property (nonatomic, strong) NSLayoutConstraint *aspect;
@property (nonatomic, strong) NSData *png;
@property (nonatomic, copy) NSArray<NSData *> *pagePNGs;
@property (nonatomic) BOOL textFallbackOnly;
@property (nonatomic) NSUInteger renderGeneration;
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
    [self.stack addArrangedSubview:WXOrderAction(@"订单模板库", NO, ^{
        [weakSelf.navigationController pushViewController:[[WXOrderTemplateLibraryVC alloc] initWithStyle:UITableViewStyleInsetGrouped] animated:YES];
    })];
    [self.stack addArrangedSubview:WXOrderAction(@"保存参数", YES, ^{ [weakSelf save]; })];
}

- (void)save {
    [self.view endEditing:YES];
    if (WXSettings.shared.testMode) { [WXOrderSheetVCs showError:@"测试模式不会写入订单参数。" from:self]; return; }
    [WXAppLock.shared verifyOrderAction:^(BOOL authorized) {
        if (!authorized) return;
        NSMutableDictionary *params = [[WXOrderStore parameters] mutableCopy];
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
    if (self.catalogMode && !self.selectProduct) {
        self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"批量导入"
            style:UIBarButtonItemStylePlain target:self action:@selector(showImportProducts)];
    }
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
    self.entries = self.catalogMode ? (self.selectProduct ? [WXOrderStore variantsMatching:@""] :
        [WXOrderStore productsIncludingDisabled:YES]) : [WXOrderStore ordersForCustomer:self.customer status:self.status];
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
        cell.detailTextLabel.text = [NSString stringWithFormat:@"%@%@/米%@",[entry[@"height"] length] ?
            [NSString stringWithFormat:@"%@米 · ",entry[@"height"]] : @"",
            [WXOrderEngine yuan:entry[@"price"]], [entry[@"disabled"] boolValue] ? @" · 已停用" : @""];
    } else {
        NSDictionary *status = @{@"pending":@"待确认",@"confirmed":@"已成单",@"returned":@"已退货"};
        NSDictionary *first = [entry[@"items_json"] firstObject];
        cell.textLabel.text = first[@"product_name"];
        cell.detailTextLabel.text = [NSString stringWithFormat:@"%@ · %@米 · %@\n%@",
            status[entry[@"status"]], entry[@"total_meterage"], [WXOrderEngine yuan:entry[@"payable_amount"]], entry[@"order_id"]];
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
        [self showPendingActions:entry];
    } else if ([self.status isEqual:@"confirmed"]) {
        [self beginReturn:entry];
    } else {
        [self showActions:entry];
    }
}

- (void)showPendingActions:(NSDictionary *)order {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"待确认订单" message:order[@"order_id"]
        preferredStyle:UIAlertControllerStyleAlert];
    __weak typeof(self) weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"确认成单" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf confirm:order]; });
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"修改重出" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        WXOrderListVC *list = weakSelf;
        if (!list) return;
        void (^reviseBlock)(NSDictionary *) = list.revise;
        [list dismissViewControllerAnimated:YES completion:^{ if (reviseBlock) reviseBlock(order); }];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"关闭" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}
- (void)showImportProducts {
    WXOrderFormVC *form = [WXOrderFormVC new];
    form.title = @"批量导入常用产品";
    [form loadViewIfNeeded];
    UITextView *input = [UITextView new];
    input.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    input.textColor = UIColor.labelColor;
    input.backgroundColor = WXUISecondarySurface();
    [input.heightAnchor constraintGreaterThanOrEqualToConstant:135].active = YES;
    [form.stack addArrangedSubview:WXOrderParagraph(@"每行输入 品名 高度 单价。已有门幅价格保留，每品名最多 40 个门幅。")];
    [form.stack addArrangedSubview:input];
    __weak WXOrderFormVC *page = form;
    __weak typeof(self) weakSelf = self;
    [form.stack addArrangedSubview:WXOrderAction(@"核对导入预览",YES,^{
        [input resignFirstResponder];
        NSError *error = nil;
        NSArray *items = [WXOrderStore parseProductImport:input.text error:&error];
        if (!items) { [WXOrderSheetVCs showError:error.localizedDescription from:page]; return; }
        NSDictionary *summary = [WXOrderStore previewProductImport:items];
        WXOrderFormVC *preview = [WXOrderFormVC new];
        preview.title = @"核对产品导入";
        [preview loadViewIfNeeded];
        NSString *stats = [NSString stringWithFormat:@"共 %lu 行：新增 %@ · 已有保留 %@ · 价格冲突保留 %@ · 超限 %@。",
            (unsigned long)items.count, summary[@"added"], summary[@"existing"], summary[@"conflicts"], summary[@"overflow"]];
        [preview.stack addArrangedSubview:WXOrderParagraph(stats)];
        for (NSDictionary *item in summary[@"items"]) {
            NSString *st = item[@"import_status"];
            NSString *tag = [st isEqual:@"added"] ? @"新增" :
                ([st isEqual:@"existing"] ? @"已有" :
                ([st isEqual:@"conflict"] ? [NSString stringWithFormat:@"冲突保留原价 %@", [WXOrderEngine yuan:item[@"existing_price"]]] : @"超出 40 门幅上限"));
            [preview.stack addArrangedSubview:WXOrderParagraph([NSString stringWithFormat:@"%@ · %@米 · %@/米（%@）",
                item[@"product_name"],item[@"height"],[WXOrderEngine yuan:item[@"unit_price"]],tag])];
        }
        __weak WXOrderFormVC *weakPreview = preview;
        BOOL hasOverflow = [summary[@"overflow"] integerValue] > 0;
        UIButton *confirmBtn = WXOrderAction(hasOverflow ? @"存在超限行，请返回精简" : @"确认入库", YES, ^{
            [WXAppLock.shared verifyOrderAction:^(BOOL allowed) {
                if (!allowed || WXSettings.shared.testMode) return;
                NSError *failure = nil;
                if ([WXOrderStore importProducts:items error:&failure]) {
                    [weakSelf.navigationController popToViewController:weakSelf animated:YES];
                    [weakSelf reload];
                } else [WXOrderSheetVCs showError:failure.localizedDescription from:weakPreview];
            }];
        });
        confirmBtn.enabled = !hasOverflow;
        [preview.stack addArrangedSubview:confirmBtn];
        [page.navigationController pushViewController:preview animated:YES];
    })];
    [self.navigationController pushViewController:form animated:YES];
}

- (void)editProduct:(NSDictionary *)product {
    if (!WXAppLock.shared.isPasswordSet) {
        [WXOrderSheetVCs showError:@"请先在数据与安全中设置管理密码。" from:self];
        return;
    }
    __weak typeof(self) weakSelf = self;
    [WXAppLock.shared verifyOrderAction:^(BOOL authorized) {
        WXOrderListVC *list = weakSelf;
        if (!authorized || !list) return;
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:product[@"name"]
            message:@"修改默认单价将同步更新同价门幅，仅影响后续订单。" preferredStyle:UIAlertControllerStyleAlert];
        [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
            field.placeholder = @"默认单价/米"; field.text = product[@"price"]; field.keyboardType = UIKeyboardTypeDecimalPad;
            WXOrderSheetAttachYuanLeftView(field);
        }];
        BOOL disabled = [product[@"disabled"] boolValue];
        __weak UIAlertController *weakAlert = alert;
        [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [alert addAction:[UIAlertAction actionWithTitle:@"保存价格" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            [weakSelf saveProduct:product price:weakAlert.textFields.firstObject.text disabled:disabled];
        }]];
        [alert addAction:[UIAlertAction actionWithTitle:disabled ? @"恢复使用" : @"停用"
            style:disabled ? UIAlertActionStyleDefault : UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
            [weakSelf saveProduct:product price:product[@"price"] disabled:!disabled];
        }]];
        [list presentViewController:alert animated:YES completion:nil];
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
    if (![WXOrderCoordinator customer:order[@"wxid"] matchesLockedChat:self.lockedChat]) {
        [WXOrderSheetVCs showError:@"当前聊天与订单客户不匹配。" from:self];
        return;
    }
    WXOrderFormVC *form = [WXOrderFormVC new];
    form.title = @"确认成单";
    [form loadViewIfNeeded];
    [form.stack addArrangedSubview:WXOrderParagraph([WXOrderEngine confirmationTextForOrder:order
        customerName:order[@"customer_name"] params:[WXOrderStore parameters]])];
    UISwitch *acknowledge = [UISwitch new], *notify = [UISwitch new];
    notify.on = WXSettings.shared.autoFillNotice;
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
        NSString *active = list.lockedChat;
        NSError *error = nil;
        NSDictionary *result = [WXOrderCoordinator confirmOrder:order currentChat:active ?: @"" acknowledged:acknowledge.on
            reply:reply.text error:&error];
        if (!result) { [WXOrderSheetVCs showError:error.localizedDescription from:weakForm]; return; }
        committed = YES;
        [list dismissViewControllerAnimated:YES completion:^{
            if (list.changed) list.changed();
            if (notify.on && list.notice && list.lockedChat.length) {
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
    __weak typeof(self) weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"查看或补发确认单" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        dispatch_async(dispatch_get_main_queue(), ^{ [WXOrderSheetVCs presentSlip:order from:weakSelf]; });
    }]];
    if ([order[@"status"] isEqual:@"pending"]) {
        [alert addAction:[UIAlertAction actionWithTitle:@"修改重出" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [NSNotificationCenter.defaultCenter postNotificationName:@"WXOpenQuickDrawerForWxidNotification" object:weakSelf
                    userInfo:@{@"wxid":order[@"wxid"],@"pendingOrder":order}];
            });
        }]];
    }
    if ([order[@"status"] isEqual:@"confirmed"]) {
        [alert addAction:[UIAlertAction actionWithTitle:@"已成单改单" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf startEdit:order]; });
        }]];
        [alert addAction:[UIAlertAction actionWithTitle:@"整单退货" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
            dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf beginReturn:order]; });
        }]];
    }
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)startEdit:(NSDictionary *)order {
    if (!WXAppLock.shared.isPasswordSet) { [WXOrderSheetVCs showError:@"请先在数据与安全中设置管理密码。" from:self]; return; }
    __weak typeof(self) weakSelf = self;
    [WXAppLock.shared verifyOrderAction:^(BOOL allowed) {
        WXOrderListVC *list = weakSelf;
        if (!allowed || !list) return;
        WXOrderFormVC *form = [WXOrderFormVC new];
        form.title = @"已成单改单";
        [form loadViewIfNeeded];
        WXOrderTabView *editor = [[WXOrderTabView alloc] initWithHost:form customer:order[@"wxid"] name:order[@"customer_name"] isolatedDraft:YES];
        [editor editExistingOrder:order];
        [form.stack addArrangedSubview:editor];
        [form.stack addArrangedSubview:editor.footerView];
        [list.navigationController pushViewController:form animated:YES];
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
    WXOrderPreviewVC *preview = [WXOrderPreviewVC new];
    preview.order = order;
    WXOrderPresent(host,preview);
}

+ (void)presentDraftPreview:(NSDictionary *)draft from:(UIViewController *)host replacing:(NSDictionary *)pending saved:(void (^)(void))saved {
    WXOrderPreviewVC *preview = [WXOrderPreviewVC new];
    preview.order = draft; preview.replacing = pending; preview.saved = saved; preview.allowsSave = YES;
    WXOrderPresent(host,preview);
}

+ (WXOrderListVC *)list:(NSString *)title customer:(NSString *)customer status:(NSString *)status {
    WXOrderListVC *list = [[WXOrderListVC alloc] initWithStyle:UITableViewStyleInsetGrouped];
    list.title = title;
    list.customer = customer;
    list.status = status;
    return list;
}
+ (void)presentPendingForCustomer:(NSString *)customer from:(UIViewController *)host lockedChat:(NSString *)chat
    notice:(void (^)(NSString *))notice changed:(void (^)(void))changed revise:(void (^)(NSDictionary *))revise {
    WXOrderListVC *list = [self list:@"待确认订单" customer:customer status:@"pending"];
    list.lockedChat = chat; list.notice = notice; list.changed = changed; list.revise = revise;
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

@implementation WXOrderPreviewVC
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"销货确认单";
    self.navigationItem.rightBarButtonItem = WXOrderCloseItem(self,@selector(close));
    self.base = [WXOrderStore parameters];
    self.design = [WXSalesSlipTemplates activeWithParameters:self.base];
    UIScrollView *selector = [UIScrollView new];
    selector.showsHorizontalScrollIndicator = NO;
    UIStackView *templates = WXUIStack(@[], UILayoutConstraintAxisHorizontal, 8);
    templates.translatesAutoresizingMaskIntoConstraints = NO;
    [selector addSubview:templates];
    [NSLayoutConstraint activateConstraints:@[
        [selector.heightAnchor constraintEqualToConstant:48],
        [templates.leadingAnchor constraintEqualToAnchor:selector.contentLayoutGuide.leadingAnchor],
        [templates.trailingAnchor constraintEqualToAnchor:selector.contentLayoutGuide.trailingAnchor],
        [templates.topAnchor constraintEqualToAnchor:selector.contentLayoutGuide.topAnchor],
        [templates.bottomAnchor constraintEqualToAnchor:selector.contentLayoutGuide.bottomAnchor],
        [templates.heightAnchor constraintEqualToAnchor:selector.frameLayoutGuide.heightAnchor]]];
    __weak typeof(self) weakSelf = self;
    for (NSDictionary *design in [WXSalesSlipTemplates allWithParameters:self.base]) {
        UIButton *select = WXOrderAction(design[@"name"],NO,^{ weakSelf.design = design; [weakSelf render]; });
        [templates addArrangedSubview:select];
    }
    [self.stack addArrangedSubview:selector];
    self.hidePrices = [UISwitch new];
    self.hidePrices.on = ![self.base[@"show_unit_price"] boolValue];
    [self.hidePrices addTarget:self action:@selector(render) forControlEvents:UIControlEventValueChanged];
    [self.stack addArrangedSubview:WXOrderToggle(@"隐藏价格",self.hidePrices)];
    self.renderStatus = WXOrderParagraph(@"");
    [self.stack addArrangedSubview:self.renderStatus];
    self.slip = [UIImageView new];
    self.slip.contentMode = UIViewContentModeScaleAspectFit;
    self.slip.isAccessibilityElement = YES;
    self.slip.accessibilityLabel = @"销货确认单图片";
    [self.stack addArrangedSubview:self.slip];
    self.extraPages = WXUIStack(@[], UILayoutConstraintAxisVertical, 10);
    self.extraPages.hidden = YES;
    [self.stack addArrangedSubview:self.extraPages];
    self.primary = WXOrderAction(self.allowsSave ? @"确定生成（待确认）" : @"复制确认单图片",YES,^{ [weakSelf finish]; });
    [self.stack addArrangedSubview:self.primary];
    [self.stack addArrangedSubview:WXOrderAction(@"复制核对文字",NO,^{
        WXOrderPreviewVC *page = weakSelf;
        NSDictionary *params = [page selectedParameters];
        UIPasteboard.generalPasteboard.string = [WXOrderEngine confirmationTextForOrder:page.order
            customerName:page.order[@"customer_name"] ?: @"" params:params];
    })];
    [self.stack addArrangedSubview:WXOrderAction(@"复制仓库细码清单",NO,^{
        WXOrderPreviewVC *page = weakSelf;
        NSString *customer = page.order[@"customer_name"] ?: @"";
        UIPasteboard.generalPasteboard.string = [WXOrderEngine warehouseChecklistForOrders:@[page.order]
            dayText:@"" shippedCount:0 customerNameMap:@{page.order[@"wxid"]:customer}
            params:[page selectedParameters] copiedAt:NSDate.date];
    })];
    [self render];
}
- (NSDictionary *)selectedParameters {
    NSMutableDictionary *params = [self.base mutableCopy];
    params[@"show_unit_price"] = @YES;
    return [WXSalesSlipTemplates renderParameters:params template:self.design hidePrices:self.hidePrices.on];
}
- (void)render {
    NSUInteger generation = ++self.renderGeneration;
    self.primary.enabled = NO;
    self.png = nil;
    self.pagePNGs = nil;
    self.textFallbackOnly = NO;
    self.slip.hidden = YES;
    for (UIView *v in [self.extraPages.arrangedSubviews copy]) [v removeFromSuperview];
    self.extraPages.hidden = YES;
    self.aspect.active = NO;
    [self.primary setTitle:(self.allowsSave ? @"确定生成（待确认）" : @"复制确认单图片") forState:UIControlStateNormal];
    self.renderStatus.text = [NSString stringWithFormat:@"%@ · 正在生成确认单…",self.design[@"name"]];
    __weak typeof(self) weakSelf = self;
    [WXSalesSlipRenderer renderAsyncForOrder:self.order customerName:self.order[@"customer_name"] ?: @""
        customerLevel:nil params:[self selectedParameters] completion:^(WXSalesSlipRenderResult *result) {
        WXOrderPreviewVC *page = weakSelf;
        if (!page || generation != page.renderGeneration) return;
        if (!result.image || !result.pngData) {
            page.textFallbackOnly = YES;
            page.renderStatus.text = page.allowsSave ?
                @"当前单据过长，已切换核对文字落单；点击下方按钮仍可生成待确认单并复制核对文字。" :
                @"当前单据过长或无法完整生成；可复制核对文字。";
            if (page.allowsSave) {
                [page.primary setTitle:@"确定生成（待确认 · 复制文字）" forState:UIControlStateNormal];
                page.primary.enabled = YES;
            }
            return;
        }
        NSUInteger pageCount = result.pages.count;
        page.renderStatus.text = pageCount > 1 ?
            [NSString stringWithFormat:@"%@ · 已自动分页（共 %lu 页）", page.design[@"name"], (unsigned long)pageCount] :
            page.design[@"name"];
        page.slip.image = result.image;
        page.slip.hidden = NO;
        page.aspect = [page.slip.heightAnchor constraintEqualToAnchor:page.slip.widthAnchor
            multiplier:(CGFloat)result.pixelHeight/result.pixelWidth];
        page.aspect.active = YES;
        if (pageCount > 1) {
            for (NSUInteger i = 1; i < pageCount; i++) {
                UIImage *extra = result.pages[i];
                UIImageView *iv = [[UIImageView alloc] initWithImage:extra];
                iv.contentMode = UIViewContentModeScaleAspectFit;
                CGFloat pw = MAX(1.0, (CGFloat)CGImageGetWidth(extra.CGImage));
                CGFloat ph = MAX(1.0, (CGFloat)CGImageGetHeight(extra.CGImage));
                [iv.heightAnchor constraintEqualToAnchor:iv.widthAnchor multiplier:ph / pw].active = YES;
                [page.extraPages addArrangedSubview:iv];
            }
            page.extraPages.hidden = NO;
        }
        page.png = result.pngData;
        page.pagePNGs = result.pagePNGs ?: @[result.pngData];
        page.primary.enabled = YES;
    }];
}
- (void)finish {
    if (!self.primary.enabled || (!self.png && !self.textFallbackOnly)) return;
    if (self.allowsSave) {
        NSError *error = nil;
        if (![WXOrderCoordinator savePendingPreview:self.order replacing:self.replacing error:&error]) {
            [WXOrderSheetVCs showError:error.localizedDescription from:self]; return;
        }
        self.primary.enabled = NO;
    }
    if (self.textFallbackOnly) {
        UIPasteboard.generalPasteboard.string = [WXOrderEngine confirmationTextForOrder:self.order
            customerName:self.order[@"customer_name"] ?: @"" params:[self selectedParameters]];
    } else if (self.pagePNGs.count > 1) {
        NSMutableArray<NSDictionary<NSString *, id> *> *pbItems = [NSMutableArray arrayWithCapacity:self.pagePNGs.count];
        for (NSData *d in self.pagePNGs) [pbItems addObject:@{@"public.png": d}];
        UIPasteboard.generalPasteboard.items = pbItems;
    } else {
        [UIPasteboard.generalPasteboard setData:self.png forPasteboardType:@"public.png"];
    }
    if (self.allowsSave) {
        if (self.saved) self.saved();
        [self dismissViewControllerAnimated:YES completion:nil];
    }
    NSString *msg = self.textFallbackOnly ? @"已生成待确认单并复制核对文字" :
        (self.allowsSave && !WXSettings.shared.testMode ? @"已生成待确认单并复制图片" : @"已复制确认单图片");
    [WXMemberUI showToast:msg];
}
@end

@implementation WXOrderTemplateLibraryVC
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"订单模板库";
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"导入 JSON"
        style:UIBarButtonItemStylePlain target:self action:@selector(importJSON)];
}
- (NSArray *)designs { return [WXSalesSlipTemplates allWithParameters:[WXOrderStore parameters]]; }
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section { return self.designs.count; }
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    NSDictionary *design = self.designs[path.row];
    cell.textLabel.text = design[@"name"];
    cell.detailTextLabel.text = path.row < 3 ? @"内置模板" : @"自定义模板";
    cell.accessoryType = [design[@"id"] isEqual:[WXOrderStore parameters][@"default_template"]] ?
        UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryDisclosureIndicator;
    return cell;
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)path {
    [table deselectRowAtIndexPath:path animated:YES];
    NSDictionary *design = self.designs[path.row];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:design[@"name"] message:nil preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"复制模板 JSON" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        UIPasteboard.generalPasteboard.string = [WXSalesSlipTemplates JSONForTemplate:design];
        [WXMemberUI showToast:@"模板 JSON 已复制"];
    }]];
    __weak typeof(self) weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"设为默认" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf change:^(NSMutableDictionary *parameters) { parameters[@"default_template"] = design[@"id"]; } done:nil];
        });
    }]];
    if (path.row >= 3) [alert addAction:[UIAlertAction actionWithTitle:@"删除自定义模板" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf change:^(NSMutableDictionary *parameters) {
                [parameters addEntriesFromDictionary:[WXSalesSlipTemplates parametersByDeletingTemplateID:design[@"id"] from:parameters]];
            } done:nil];
        });
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}
- (void)change:(void (^)(NSMutableDictionary *parameters))change done:(void (^)(void))done {
    [WXAppLock.shared verifyOrderAction:^(BOOL allowed) {
        if (!allowed || WXSettings.shared.testMode) return;
        NSMutableDictionary *params = [[WXOrderStore parameters] mutableCopy];
        change(params);
        NSError *error = nil;
        if ([WXOrderStore saveParameters:params error:&error]) {
            [self.tableView reloadData];
            if (done) done();
        } else [WXOrderSheetVCs showError:error.localizedDescription from:self.navigationController.topViewController];
    }];
}
- (void)importJSON {
    WXOrderFormVC *form = [WXOrderFormVC new];
    form.title = @"导入订单模板";
    [form loadViewIfNeeded];
    UITextView *input = [UITextView new];
    input.font = [UIFont monospacedSystemFontOfSize:14 weight:UIFontWeightRegular];
    input.backgroundColor = WXUISecondarySurface();
    [input.heightAnchor constraintGreaterThanOrEqualToConstant:180].active = YES;
    [form.stack addArrangedSubview:WXOrderParagraph(@"粘贴订单模板 JSON。可先从内置模板复制范本。")];
    [form.stack addArrangedSubview:input];
    __weak typeof(self) weakSelf = self;
    __weak WXOrderFormVC *weakForm = form;
    [form.stack addArrangedSubview:WXOrderAction(@"校验并预览",YES,^{
        [input resignFirstResponder];
        NSError *error = nil;
        NSDictionary *design = [WXSalesSlipTemplates parseJSON:input.text error:&error];
        if (!design) { [WXOrderSheetVCs showError:error.localizedDescription from:weakForm]; return; }
        for (NSDictionary *old in weakSelf.designs) {
            if ([old[@"id"] isEqual:design[@"id"]]) {
                [WXOrderSheetVCs showError:@"此模板 ID 已存在，请修改后导入。" from:weakForm]; return;
            }
        }
        [weakSelf showTemplatePreview:design];
    })];
    [self.navigationController pushViewController:form animated:YES];
}
- (void)showTemplatePreview:(NSDictionary *)design {
    WXOrderFormVC *preview = [WXOrderFormVC new];
    preview.title = design[@"name"];
    [preview loadViewIfNeeded];
    NSDictionary *item = [WXOrderEngine buildFabricNamed:@"示例面料" height:@"2.8" color:@"01#" lengths:@"38+42.5+25" price:@"28" error:nil];
    NSDictionary *demo = [WXOrderCoordinator createOrderForCustomer:@"template-demo" name:@"示例客户" items:@[item]
        freight:@"20" points:nil remark:@"" previewOnly:YES error:nil];
    UILabel *status = WXOrderParagraph(@"正在生成示例单据…");
    [preview.stack addArrangedSubview:status];
    [self.navigationController pushViewController:preview animated:YES];
    __weak typeof(self) weakSelf = self;
    __weak WXOrderFormVC *weakPreview = preview;
    NSDictionary *params = [WXSalesSlipTemplates renderParameters:[WXOrderStore parameters] template:design hidePrices:NO];
    [WXSalesSlipRenderer renderAsyncForOrder:demo customerName:@"示例客户" customerLevel:nil params:params
        completion:^(WXSalesSlipRenderResult *result) {
        WXOrderFormVC *page = weakPreview;
        if (!page) return;
        if (!result.image) { status.text = @"模板无法生成示例图。"; return; }
        status.text = @"示例单据";
        UIImageView *image = [[UIImageView alloc] initWithImage:result.image];
        [image.heightAnchor constraintEqualToAnchor:image.widthAnchor multiplier:(CGFloat)result.pixelHeight/result.pixelWidth].active = YES;
        [page.stack addArrangedSubview:image];
        [page.stack addArrangedSubview:WXOrderAction(@"确认入库",YES,^{
            [weakSelf change:^(NSMutableDictionary *parameters) {
                NSArray *raw = parameters[@"custom_templates"] ?: @[];
                parameters[@"custom_templates"] = [raw arrayByAddingObject:[WXSalesSlipTemplates JSONForTemplate:design]];
            } done:^{ [weakSelf.navigationController popToViewController:weakSelf animated:YES]; }];
        })];
    }];
}
@end
