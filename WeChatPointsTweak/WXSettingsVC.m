//
//  WXSettingsVC.m
//  WeChatPoints
//

#import "WXMemberUI.h"
#import "WXFreightFormVC.h"
#import "WXSettingsVC.h"
#import "WXSettings.h"
#import "WXMemberCommand.h"
#import "WXPointsStore.h"
#import "WXAppLock.h"
#import "WXFreightStore.h"
#import "WXUIHelper.h"
#import "../Repurchase/WXRepurchaseCommon.h"
#import "WXPluginRegister.h"
#import "WXConfig.h"
#import "WXSyncService.h"
#import "WXContactHelper.h"
#import "WXPluginBridge.h"
#import "WXMemberWorkbenchVC.h"
#import "WXMemberCustomerVC.h"
#import "WXSettingsHubVC.h"
#import "WXOrderSheetVCs.h"
#import "../Repurchase/WXRepurchaseVC.h"

extern NSString * const kWXSettingsPanelDidClose;

#pragma mark - 输入框快捷标签工具条（编辑客户备注/标签时一键预选）

/// 挂在 UITextField.inputAccessoryView 上：一排预设按钮，点一下追加到输入框，不覆盖已输入内容。
@interface WXQuickNoteBar : UIView
@property (nonatomic, weak) UITextField *targetField;
@end

@implementation WXQuickNoteBar

- (instancetype)initWithNotes:(NSArray<NSString *> *)notes target:(UITextField *)field {
    self = [super initWithFrame:CGRectMake(0, 0, [UIScreen mainScreen].bounds.size.width, 44)];
    if (self) {
        self.targetField = field;
        self.backgroundColor = [UIColor secondarySystemBackgroundColor];
        UIScrollView *scroll = [[UIScrollView alloc] initWithFrame:self.bounds];
        scroll.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        scroll.showsHorizontalScrollIndicator = NO;
        CGFloat x = 8;
        for (NSString *note in notes) {
            if (note.length == 0) continue;
            UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
            b.titleLabel.font = [UIFont systemFontOfSize:13];
            [b setTitle:note forState:UIControlStateNormal];
            b.backgroundColor = [UIColor tertiarySystemBackgroundColor];
            b.layer.cornerRadius = 12;
            b.tag = 1;
            CGSize sz = [note sizeWithAttributes:@{NSFontAttributeName:b.titleLabel.font}];
            b.frame = CGRectMake(x, 8, sz.width + 20, 28);
            [b addTarget:self action:@selector(noteTapped:) forControlEvents:UIControlEventTouchUpInside];
            [scroll addSubview:b];
            x += sz.width + 28;
        }
        scroll.contentSize = CGSizeMake(x + 8, 44);
        [self addSubview:scroll];
    }
    return self;
}

- (void)noteTapped:(UIButton *)sender {
    NSString *note = [sender titleForState:UIControlStateNormal];
    UITextField *tf = self.targetField;
    if (!tf || note.length == 0) return;
    NSString *cur = tf.text ?: @"";
    NSString *sep = cur.length == 0 ? @"" : @"，";
    tf.text = [cur stringByAppendingFormat:@"%@%@", sep, note];
}

@end

/// 关闭当前页面：能 pop 就 pop（在 nav 栈里且不是 root），否则 dismiss（modal 的 nav root 或普通 present）。
/// 修复：文案块/板块排序页是 present 出来的 nav 的 root，popViewController 对 root 无效导致卡死。
static void WXPopOrDismiss(UIViewController *vc) {
    UINavigationController *nav = vc.navigationController;
    if (nav && nav.viewControllers.count > 1) {
        [nav popViewControllerAnimated:YES];
        return;
    }
    if (nav && nav.presentingViewController) {
        [nav dismissViewControllerAnimated:YES completion:nil];
        return;
    }
    if (vc.presentingViewController) {
        [vc dismissViewControllerAnimated:YES completion:nil];
        return;
    }
    if (nav) [nav popViewControllerAnimated:YES];
}

#pragma mark - 多行文本编辑器

@interface WXTextEditorVC : UIViewController
@property (nonatomic, copy) NSString *initialText;
@property (nonatomic, copy) NSString *editorTitle;
@property (nonatomic, copy) NSString *tips;
@property (nonatomic, copy) NSString *footerTip;
@property (nonatomic, copy) NSString *resetButtonTitle;
@property (nonatomic, copy) NSString *(^onReset)(void);
@property (nonatomic, copy) NSString *(^validateBeforeSave)(NSString *text);
@property (nonatomic, copy) void (^onSave)(NSString *text);
@property (nonatomic, copy) BOOL (^saveValidatedText)(NSString *text);
@property (nonatomic, strong) UITextView *textView;
@property (nonatomic, strong) UIMenu *editorMenu;
@property (nonatomic, copy) NSString *(^renderPreview)(NSString *);
@end

@interface WXTextEditorVC ()
@property (nonatomic, strong) NSLayoutConstraint *bottomConstraint;
@property (nonatomic, strong) UITextView *previewText;
@end

@implementation WXTextEditorVC

- (void)viewDidLoad {
    [super viewDidLoad];
    WXUIStylePage(self);
    self.title = self.editorTitle ?: @"编辑";
    self.navigationItem.leftBarButtonItem =
        [[UIBarButtonItem alloc] initWithTitle:@"取消" style:UIBarButtonItemStylePlain
                                        target:self action:@selector(cancel)];
    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithTitle:@"保存" style:UIBarButtonItemStyleDone
                                        target:self action:@selector(save)];
    if (self.editorMenu) {
        UIBarButtonItem *options = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"ellipsis.circle"]
            menu:self.editorMenu];
        options.accessibilityLabel = @"文案操作";
        self.navigationItem.rightBarButtonItems = @[self.navigationItem.rightBarButtonItem, options];
    }

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    UIView *toolbar = nil;
    UILabel *tipsLabel = nil;
    if (self.tips.length > 0) {
        tipsLabel = [UILabel new];
        tipsLabel.translatesAutoresizingMaskIntoConstraints = NO;
        tipsLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
        tipsLabel.adjustsFontForContentSizeCategory = YES;
        tipsLabel.textColor = [UIColor secondaryLabelColor];
        tipsLabel.numberOfLines = 0;
        tipsLabel.text = self.tips;
        toolbar = WXUICardWithContent(tipsLabel, WXUIAccentSurface(), 10);
    }
    if (self.renderPreview) {
        UISegmentedControl *switcher = [[UISegmentedControl alloc] initWithItems:@[@"模板编辑", @"微信预览"]];
        switcher.selectedSegmentIndex = 0;
        switcher.accessibilityIdentifier = @"notice-preview-switch";
        [switcher addTarget:self action:@selector(switchPreview:) forControlEvents:UIControlEventValueChanged];
        [switcher.heightAnchor constraintGreaterThanOrEqualToConstant:WXUIMinimumTarget].active = YES;
        toolbar = WXUIStack(toolbar ? @[switcher, toolbar] : @[switcher], UILayoutConstraintAxisVertical, 8);
    }
    if (toolbar) {
        toolbar.translatesAutoresizingMaskIntoConstraints = NO;
        [self.view addSubview:toolbar];
        [NSLayoutConstraint activateConstraints:@[
            [toolbar.topAnchor constraintEqualToAnchor:safe.topAnchor constant:12],
            [toolbar.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:16],
            [toolbar.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-16]
        ]];
    }

    self.textView = [UITextView new];
    self.textView.translatesAutoresizingMaskIntoConstraints = NO;
    self.textView.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    self.textView.adjustsFontForContentSizeCategory = YES;
    self.textView.text = self.initialText ?: @"";
    self.textView.textColor = [UIColor labelColor];
    self.textView.backgroundColor = WXUISurface();
    self.textView.layer.cornerRadius = 12;
    self.textView.textContainerInset = UIEdgeInsetsMake(12, 10, 12, 10);
    [self.view addSubview:self.textView];

    UIView *footerBar = nil;
    if (self.footerTip.length > 0 || self.resetButtonTitle.length > 0) {
        NSMutableArray<UIView *> *footerItems = [NSMutableArray array];
        if (self.footerTip.length > 0) {
            UILabel *ft = [UILabel new];
            ft.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
            ft.adjustsFontForContentSizeCategory = YES;
            ft.textColor = [UIColor secondaryLabelColor];
            ft.numberOfLines = 0;
            ft.text = self.footerTip;
            [footerItems addObject:ft];
        }
        if (self.resetButtonTitle.length > 0) {
            UIButton *resetBtn = [UIButton buttonWithType:UIButtonTypeSystem];
            [resetBtn setTitle:self.resetButtonTitle forState:UIControlStateNormal];
            resetBtn.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
            resetBtn.backgroundColor = WXUISurface();
            resetBtn.layer.cornerRadius = 10;
            [resetBtn.heightAnchor constraintGreaterThanOrEqualToConstant:40].active = YES;
            [resetBtn addTarget:self action:@selector(resetToDefaultText) forControlEvents:UIControlEventTouchUpInside];

            UIButton *saveBtn = [UIButton buttonWithType:UIButtonTypeSystem];
            [saveBtn setTitle:@"保存" forState:UIControlStateNormal];
            [saveBtn setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
            saveBtn.titleLabel.font = [UIFont boldSystemFontOfSize:15];
            saveBtn.backgroundColor = WXUIAccent();
            saveBtn.layer.cornerRadius = 10;
            [saveBtn.heightAnchor constraintGreaterThanOrEqualToConstant:40].active = YES;
            [saveBtn addTarget:self action:@selector(save) forControlEvents:UIControlEventTouchUpInside];

            UIStackView *btnRow = WXUIStack(@[resetBtn, saveBtn], UILayoutConstraintAxisHorizontal, 10);
            btnRow.distribution = UIStackViewDistributionFillEqually;
            [footerItems addObject:btnRow];
        }
        footerBar = WXUIStack(footerItems, UILayoutConstraintAxisVertical, 8);
        footerBar.translatesAutoresizingMaskIntoConstraints = NO;
        [self.view addSubview:footerBar];
        [NSLayoutConstraint activateConstraints:@[
            [footerBar.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:16],
            [footerBar.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-16],
        ]];
    }

    NSLayoutYAxisAnchor *topAnchor = toolbar ? toolbar.bottomAnchor : safe.topAnchor;
    if (footerBar) {
        self.bottomConstraint = [footerBar.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-14];
        [NSLayoutConstraint activateConstraints:@[
            [self.textView.topAnchor constraintEqualToAnchor:topAnchor constant:(toolbar ? 10 : 16)],
            [self.textView.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:16],
            [self.textView.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-16],
            [self.textView.bottomAnchor constraintEqualToAnchor:footerBar.topAnchor constant:-10],
            self.bottomConstraint,
        ]];
        if (@available(iOS 15.0, *)) {
            self.bottomConstraint.active = NO;
            [footerBar.bottomAnchor constraintEqualToAnchor:self.view.keyboardLayoutGuide.topAnchor constant:-10].active = YES;
        } else {
            [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(keyboardMoved:)
                name:UIKeyboardWillChangeFrameNotification object:nil];
        }
    } else {
        self.bottomConstraint = [self.textView.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-16];
        [NSLayoutConstraint activateConstraints:@[
            [self.textView.topAnchor constraintEqualToAnchor:topAnchor constant:(toolbar ? 10 : 16)],
            [self.textView.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:16],
            [self.textView.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-16],
            self.bottomConstraint,
        ]];
        if (@available(iOS 15.0, *)) {
            self.bottomConstraint.active = NO;
            [self.textView.bottomAnchor constraintEqualToAnchor:self.view.keyboardLayoutGuide.topAnchor constant:-12].active = YES;
        } else {
            [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(keyboardMoved:)
                name:UIKeyboardWillChangeFrameNotification object:nil];
        }
    }
    if (self.renderPreview) {
        self.previewText = [UITextView new];
        self.previewText.translatesAutoresizingMaskIntoConstraints = NO;
        self.previewText.backgroundColor = WXUIAccentSurface();
        self.previewText.textColor = UIColor.labelColor;
        self.previewText.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
        self.previewText.adjustsFontForContentSizeCategory = YES;
        self.previewText.textContainerInset = UIEdgeInsetsMake(14, 12, 14, 12);
        self.previewText.layer.cornerRadius = WXUIControlRadius;
        self.previewText.editable = NO;
        self.previewText.hidden = YES;
        [self.view addSubview:self.previewText];
        [NSLayoutConstraint activateConstraints:@[
            [self.previewText.topAnchor constraintEqualToAnchor:self.textView.topAnchor],
            [self.previewText.leadingAnchor constraintEqualToAnchor:self.textView.leadingAnchor],
            [self.previewText.trailingAnchor constraintEqualToAnchor:self.textView.trailingAnchor],
            [self.previewText.bottomAnchor constraintEqualToAnchor:self.textView.bottomAnchor]
        ]];
    }
}

- (void)switchPreview:(UISegmentedControl *)switcher {
    BOOL preview = switcher.selectedSegmentIndex == 1;
    if (preview) {
        [self.view endEditing:YES];
        self.previewText.text = self.renderPreview(self.textView.text);
        self.previewText.contentOffset = CGPointZero;
    }
    self.previewText.hidden = !preview;
    self.textView.hidden = preview;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)keyboardMoved:(NSNotification *)note {
    UIWindow *win = self.view.window;
    if (!win) return;
    CGRect end = [self.view convertRect:[note.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue]
                    fromCoordinateSpace:win.screen.coordinateSpace];
    CGFloat overlap = CGRectGetMaxY(self.view.bounds) - CGRectGetMinY(end) - self.view.safeAreaInsets.bottom;
    self.bottomConstraint.constant = -16 - MAX(0, overlap);
    [self.view layoutIfNeeded];
}

- (void)cancel {
    WXPopOrDismiss(self);
}

- (void)resetToDefaultText {
    if (!self.onReset) return;
    NSString *defText = self.onReset();
    if ([defText isKindOfClass:[NSString class]]) {
        self.textView.text = defText;
        if (self.previewText && !self.previewText.hidden && self.renderPreview) {
            self.previewText.text = self.renderPreview(defText);
        }
        [WXMemberUI showToast:@"已恢复默认文案，点击保存生效"];
    }
}

- (void)save {
    NSString *text = self.textView.text ?: @"";
    if (self.validateBeforeSave) {
        NSString *errMsg = self.validateBeforeSave(text);
        if (errMsg.length > 0) {
            UIAlertController *alert = [WXMemberUI alertControllerWithTitle:@"请检查文案"
                message:errMsg preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];
            [self presentViewController:alert animated:YES completion:nil];
            return;
        }
    }
    if (self.saveValidatedText && !self.saveValidatedText(text)) {
        UIAlertController *alert = [WXMemberUI alertControllerWithTitle:@"预设未保存"
            message:@"请检查正文是否为空，或稍后再试。" preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }
    if (self.onSave) self.onSave(text);
    WXPopOrDismiss(self);
}

@end

#pragma mark - 文案块排序（拖动 + 开关 + 编辑文本）

@interface WXBlocksOrderVC : UITableViewController
@property (nonatomic, strong) NSMutableArray<NSMutableDictionary *> *blocks; // 可编辑副本
@property (nonatomic, copy) NSString *titleText;
@property (nonatomic, copy) void (^onSave)(NSArray *blocks);
@end

@implementation WXBlocksOrderVC

- (void)viewDidLoad {
    [super viewDidLoad];
    WXUIStylePage(self);
    self.title = self.titleText ?: @"文案块排序";
    self.navigationItem.leftBarButtonItem =
        [[UIBarButtonItem alloc] initWithTitle:@"取消" style:UIBarButtonItemStylePlain
                                        target:self action:@selector(cancel)];
    self.navigationItem.rightBarButtonItems = @[
        [[UIBarButtonItem alloc] initWithTitle:@"保存" style:UIBarButtonItemStyleDone
                                        target:self action:@selector(save)],
        self.editButtonItem
    ];
    [self.tableView registerClass:[UITableViewCell class] forCellReuseIdentifier:@"blk"];
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 56;
}

- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s {
    return @"点行可编辑多行文案，点右上角「编辑」可拖动排序";
}

- (void)cancel {
    WXPopOrDismiss(self);
}

- (void)save {
    if (self.onSave) self.onSave(self.blocks);
    [self cancel];
}

- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s {
    return self.blocks.count;
}

- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [t dequeueReusableCellWithIdentifier:@"blk" forIndexPath:ip];
    WXUIStyleCell(c);
    NSMutableDictionary *b = self.blocks[ip.row];
    NSString *text = b[@"text"] ?: @"";
    c.textLabel.text = [text stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
    c.textLabel.numberOfLines = 2;
    c.textLabel.font = [UIFont systemFontOfSize:14];
    c.textLabel.textColor = [b[@"enabled"] boolValue] ? [UIColor labelColor] : [UIColor tertiaryLabelColor];
    // v0.13.5：排名块由「客户通知 → 客户通知显示排名」统一控制。
    // 这里不再给独立开关，否则两处开关会打架（总开关开着、块关着 → 客户看不到排名）。
    if ([b[@"key"] isEqualToString:@"rank"]) {
        UILabel *hint = [[UILabel alloc] init];
        hint.text = @"随排名开关";
        hint.font = [UIFont systemFontOfSize:12];
        hint.textColor = [UIColor secondaryLabelColor];
        [hint sizeToFit];
        c.accessoryView = hint;
        c.showsReorderControl = YES;
        return c;
    }
    UISwitch *sw = [[UISwitch alloc] init];
    sw.on = [b[@"enabled"] boolValue];
    sw.tag = ip.row;
    [sw addTarget:self action:@selector(toggleBlock:) forControlEvents:UIControlEventValueChanged];
    c.accessoryView = sw;
    c.showsReorderControl = YES;
    return c;
}

- (void)toggleBlock:(UISwitch *)sw {
    if (sw.tag < self.blocks.count) {
        [self.blocks[sw.tag] setObject:@(sw.on) forKey:@"enabled"];
    }
}

- (BOOL)tableView:(UITableView *)t canMoveRowAtIndexPath:(NSIndexPath *)ip {
    return YES;
}

- (void)tableView:(UITableView *)t moveRowAtIndexPath:(NSIndexPath *)from toIndexPath:(NSIndexPath *)to {
    NSMutableDictionary *item = self.blocks[from.row];
    [self.blocks removeObjectAtIndex:from.row];
    [self.blocks insertObject:item atIndex:to.row];
}

- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    if (ip.row >= self.blocks.count) return;
    NSMutableDictionary *b = self.blocks[ip.row];
    WXTextEditorVC *editor = [WXTextEditorVC new];
    editor.editorTitle = @"编辑文案块";
    editor.initialText = b[@"text"] ?: @"";
    editor.tips = @"可直接改文字并回车换行，支持 {占位符}。留空则该块不显示。";
    editor.onSave = ^(NSString *txt) {
        [b setObject:(txt ?: @"") forKey:@"text"];
        [t reloadRowsAtIndexPaths:@[ip] withRowAnimation:UITableViewRowAnimationFade];
    };
    if (self.navigationController) {
        [self.navigationController pushViewController:editor animated:YES];
    } else {
        UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:editor];
        [self presentViewController:nav animated:YES completion:nil];
    }
}

@end

#pragma mark - 板块顺序排序（拖动）

@interface WXSectionOrderVC : UITableViewController
@property (nonatomic, strong) NSMutableArray<NSString *> *order;
@property (nonatomic, copy) void (^onSave)(NSArray *order);
@property (nonatomic, copy) NSString *orderTitle;
@end

@implementation WXSectionOrderVC

- (void)viewDidLoad {
    [super viewDidLoad];
    WXUIStylePage(self);
    self.title = self.orderTitle ?: @"板块排序";
    self.navigationItem.leftBarButtonItem =
        [[UIBarButtonItem alloc] initWithTitle:@"取消" style:UIBarButtonItemStylePlain
                                        target:self action:@selector(cancel)];
    self.navigationItem.rightBarButtonItems = @[
        [[UIBarButtonItem alloc] initWithTitle:@"保存" style:UIBarButtonItemStyleDone
                                        target:self action:@selector(save)],
        self.editButtonItem
    ];
    [self.tableView registerClass:[UITableViewCell class] forCellReuseIdentifier:@"sec"];
    if (self.orderTitle.length) [self setEditing:YES animated:NO];
}

- (void)cancel {
    WXPopOrDismiss(self);
}

- (void)save {
    if (self.onSave) self.onSave(self.order);
    [self cancel];
}

- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s {
    return self.order.count;
}

- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [t dequeueReusableCellWithIdentifier:@"sec" forIndexPath:ip];
    WXUIStyleCell(c);
    c.textLabel.text = self.order[ip.row];
    c.textLabel.numberOfLines = 0;
    c.showsReorderControl = YES;
    return c;
}

- (BOOL)tableView:(UITableView *)t canMoveRowAtIndexPath:(NSIndexPath *)ip {
    return YES;
}

- (UITableViewCellEditingStyle)tableView:(UITableView *)t editingStyleForRowAtIndexPath:(NSIndexPath *)ip {
    return UITableViewCellEditingStyleNone;
}

- (void)tableView:(UITableView *)t moveRowAtIndexPath:(NSIndexPath *)from toIndexPath:(NSIndexPath *)to {
    NSString *item = self.order[from.row];
    [self.order removeObjectAtIndex:from.row];
    [self.order insertObject:item atIndex:to.row];
}

@end

#pragma mark - 模板库（v0.8：多套模板管理）

@interface WXTemplateLibraryVC : UITableViewController
@property (nonatomic, copy) void (^openActiveNotice)(UINavigationController *navigation);
@property (nonatomic, strong) WXSettings *cfg;
@property (nonatomic, copy) void (^onChanged)(void);   // 启用模板后回调刷新后台
@end

@implementation WXTemplateLibraryVC

- (void)viewDidLoad {
    [super viewDidLoad];
    WXUIStylePage(self);
    self.title = @"通知模板库";
    self.cfg = [WXSettings shared];
    self.navigationItem.leftBarButtonItem =
        [[UIBarButtonItem alloc] initWithTitle:@"返回" style:UIBarButtonItemStylePlain
                                        target:self action:@selector(back)];
    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd
                                                      target:self action:@selector(addTemplate)];
    [self.tableView registerClass:[UITableViewCell class] forCellReuseIdentifier:@"tpl"];
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 54;
}

- (void)back { WXPopOrDismiss(self); }

- (NSArray<NSDictionary *> *)templates { return self.cfg.noticeTemplates ?: @[]; }

- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s {
    return [self templates].count + (self.openActiveNotice ? 1 : 0);
}

- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s {
    return @"编辑当前选中的预设并保存，会同步更新拿货通知。";
}

- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *cell = [t dequeueReusableCellWithIdentifier:@"tpl" forIndexPath:ip];
    WXUIStyleCell(cell);
    if (ip.row == [self templates].count) {
        cell.textLabel.text = @"当前拿货通知";
        cell.textLabel.textColor = UIColor.labelColor;
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return cell;
    }
    NSDictionary *tpl = [self templates][ip.row];
    NSString *name = tpl[@"name"] ?: @"（未命名）";
    BOOL active = !self.cfg.memberNoticeTemplates[WXMemberPurchaseKind].length &&
        [name isEqualToString:(self.cfg.activeTemplateName ?: @"")];
    cell.textLabel.text = active ? [NSString stringWithFormat:@"✓ %@", name] : name;
    cell.textLabel.textColor = active ? WXUIAccent() : [UIColor labelColor];
    cell.accessoryType = UITableViewCellAccessoryDetailButton;
    return cell;
}

- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    if (ip.row == [self templates].count) {
        if (self.openActiveNotice) self.openActiveNotice(self.navigationController);
        return;
    }
    NSDictionary *tpl = [self templates][ip.row];
    NSString *name = tpl[@"name"];
    if (self.cfg.memberNoticeTemplates[WXMemberPurchaseKind].length) {
        UIAlertController *confirm = [WXMemberUI alertControllerWithTitle:@"应用拿货通知预设？"
            message:@"应用后会替换当前自定义的拿货文案。"
            preferredStyle:UIAlertControllerStyleAlert];
        [confirm addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [confirm addAction:[UIAlertAction actionWithTitle:@"应用预设" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            [self selectPresetNamed:name];
        }]];
        [self presentViewController:confirm animated:YES completion:nil];
        return;
    }
    [self selectPresetNamed:name];
}

- (void)selectPresetNamed:(NSString *)name {
    BOOL ok = [self.cfg applyTemplateNamed:name];
    if (ok) {
        if (self.onChanged) self.onChanged();
        [self.tableView reloadData];
        [self simpleTip:[NSString stringWithFormat:@"已启用「%@」", name]];
    } else [self simpleTip:@"预设应用失败，当前文案已保留。"];
}

- (void)tableView:(UITableView *)t accessoryButtonTappedForRowWithIndexPath:(NSIndexPath *)ip {
    NSDictionary *tpl = [self templates][ip.row];
    NSString *name = tpl[@"name"] ?: @"";
    UIAlertController *ac = [WXMemberUI alertControllerWithTitle:name
        message:@"编辑或删除这套模板"
        preferredStyle:UIAlertControllerStyleActionSheet];
    [ac addAction:[UIAlertAction actionWithTitle:@"编辑拿货预设" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [self editPurchasePresetAtIndex:ip.row];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"重命名" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [self renameTemplateAtIndex:ip.row];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"删除" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        [self deleteTemplateAtIndex:ip.row];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    ac.popoverPresentationController.sourceView = self.tableView;
    ac.popoverPresentationController.sourceRect = [self.tableView rectForRowAtIndexPath:ip];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)editPurchasePresetAtIndex:(NSUInteger)index {
    NSDictionary *tpl = [self templates][index];
    NSString *name = tpl[@"name"];
    WXTextEditorVC *editor = [WXTextEditorVC new];
    editor.editorTitle = [NSString stringWithFormat:@"%@ · 拿货预设", name ?: @"模板"];
    editor.initialText = tpl[@"addText"] ?: @"";
    editor.tips = [self.cfg.activeTemplateName isEqualToString:name]
        ? @"保存后同步到拿货通知。可直接按回车添加空行。"
        : @"保存后可在模板库选用。可直接按回车添加空行。";
    __weak typeof(self) weakSelf = self;
    editor.saveValidatedText = ^BOOL(NSString *newText) {
        __strong typeof(weakSelf) self = weakSelf;
        if (![self.cfg updatePurchasePresetNamed:name text:newText]) return NO;
        if (self.onChanged) self.onChanged();
        [self.tableView reloadData];
        return YES;
    };
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:editor];
    nav.modalPresentationStyle = UIModalPresentationFullScreen;
    [self presentViewController:nav animated:YES completion:nil];
}

- (void)renameTemplateAtIndex:(NSUInteger)index {
    NSDictionary *tpl = [self templates][index];
    NSString *old = tpl[@"name"] ?: @"";
    UIAlertController *ac = [WXMemberUI alertControllerWithTitle:@"重命名模板"
        message:nil preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) { tf.text = old; }];
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSString *newName = [ac.textFields.firstObject.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if (newName.length == 0) return;
        NSMutableArray *arr = [self.cfg.noticeTemplates mutableCopy];
        NSMutableDictionary *m = [arr[index] mutableCopy];
        m[@"name"] = newName;
        arr[index] = m;
        self.cfg.noticeTemplates = arr;
        if ([self.cfg.activeTemplateName isEqualToString:old]) self.cfg.activeTemplateName = newName;
        [self.cfg save];
        if (self.onChanged) self.onChanged();
        [self.tableView reloadData];
    }]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)deleteTemplateAtIndex:(NSUInteger)index {
    NSMutableArray *arr = [self.cfg.noticeTemplates mutableCopy];
    if (index >= arr.count) return;
    NSString *name = arr[index][@"name"];
    [arr removeObjectAtIndex:index];
    if (arr.count == 0) {
        [self simpleTip:@"至少保留一套模板"];
        return;
    }
    self.cfg.noticeTemplates = arr;
    if ([self.cfg.activeTemplateName isEqualToString:name]) {
        [self.cfg applyTemplateNamed:[arr firstObject][@"name"]];
    }
    [self.cfg save];
    if (self.onChanged) self.onChanged();
    [self.tableView reloadData];
}

- (void)addTemplate {
    UIAlertController *ac = [WXMemberUI alertControllerWithTitle:@"新建模板"
        message:@"给这套模板起个名字，之后可编辑加分/减分文案"
        preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) { tf.placeholder = @"例如：活动专版"; }];
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:@"创建" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSString *name = [ac.textFields.firstObject.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if (name.length == 0) return;
        for (NSDictionary *t in self.cfg.noticeTemplates) {
            if ([t[@"name"] isEqualToString:name]) { [self simpleTip:@"已存在同名模板"]; return; }
        }
        NSMutableArray *arr = [self.cfg.noticeTemplates mutableCopy];
        [arr addObject:@{ @"name":name,
                          @"addText":[self.cfg purchaseNoticeTemplate],
                          @"subText":self.cfg.subNoticeTemplate ?: kWXDefaultSubNoticeTemplate }];
        self.cfg.noticeTemplates = arr;
        [self.cfg save];
        [self.tableView reloadData];
        [self simpleTip:[NSString stringWithFormat:@"已创建「%@」，点右侧 ⓘ 编辑文案", name]];
    }]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)simpleTip:(NSString *)msg {
    UIAlertController *ac = [WXMemberUI alertControllerWithTitle:nil message:msg
        preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
    dispatch_async(dispatch_get_main_queue(), ^{ [self presentViewController:ac animated:YES completion:nil]; });
}

@end

#pragma mark - 设置面板

static UIColor *WXTierCardColorForLevel(NSDictionary *level, NSInteger index) {
    NSString *name = [level[@"name"] isKindOfClass:[NSString class]] ? level[@"name"] : @"";
    if ([name containsString:@"至尊"] || [name containsString:@"VIP"] || [name containsString:@"黑金"])
        return [UIColor colorWithRed:0.42 green:0.18 blue:0.78 alpha:1.0];
    if ([name containsString:@"钻石"])
        return [UIColor colorWithRed:0.14 green:0.39 blue:0.86 alpha:1.0];
    if ([name containsString:@"金"])
        return [UIColor colorWithRed:0.77 green:0.53 blue:0.10 alpha:1.0];
    if ([name containsString:@"银"])
        return [UIColor colorWithRed:0.36 green:0.45 blue:0.54 alpha:1.0];
    if ([name containsString:@"普通"])
        return [UIColor colorWithRed:0.10 green:0.42 blue:0.35 alpha:1.0];
    // 新增自定义等级扩展高级色板（8 色循环，确保新等级绝不撞色）
    NSArray<UIColor *> *palette = @[
        [UIColor colorWithRed:0.86 green:0.32 blue:0.25 alpha:1.0],
        [UIColor colorWithRed:0.06 green:0.52 blue:0.58 alpha:1.0],
        [UIColor colorWithRed:0.76 green:0.24 blue:0.52 alpha:1.0],
        [UIColor colorWithRed:0.24 green:0.36 blue:0.74 alpha:1.0],
        [UIColor colorWithRed:0.65 green:0.40 blue:0.16 alpha:1.0],
        [UIColor colorWithRed:0.16 green:0.55 blue:0.34 alpha:1.0],
        [UIColor colorWithRed:0.55 green:0.26 blue:0.68 alpha:1.0],
        [UIColor colorWithRed:0.82 green:0.45 blue:0.12 alpha:1.0]
    ];
    return palette[(NSUInteger)(MAX(0, index) % (NSInteger)palette.count)];
}

static NSString *WXTierSymbolForLevel(NSDictionary *level, NSInteger index) {
    NSString *name = [level[@"name"] isKindOfClass:[NSString class]] ? level[@"name"] : @"";
    if ([name containsString:@"至尊"] || [name containsString:@"VIP"]) return @"crown.fill";
    if ([name containsString:@"钻石"]) return @"diamond.fill";
    if ([name containsString:@"金"]) return @"star.circle.fill";
    if ([name containsString:@"银"]) return @"medal.fill";
    if ([name containsString:@"普通"]) return @"person.crop.circle.fill";
    NSArray *syms = @[@"rosette", @"seal.fill", @"sparkles", @"shield.lefthalf.filled", @"flame.fill", @"leaf.fill"];
    return syms[(NSUInteger)(MAX(0, index) % (NSInteger)syms.count)];
}

static UIColor *WXSettingsBrandColor(void);
static UIImage *WXSettingsRowIcon(NSString *symbol, UIColor *tint);

@interface WXLevelCustomersVC : UITableViewController
@property (nonatomic, copy) NSArray<NSDictionary *> *levels;
@property (nonatomic, copy) NSDictionary<NSNumber *, NSArray<NSString *> *> *groups;
@property (nonatomic, strong) NSMutableSet<NSNumber *> *expandedSections;
@property (nonatomic, copy) NSDictionary<NSString *, NSNumber *> *freightBalances;
@end

@implementation WXLevelCustomersVC
- (instancetype)initWithStyle:(UITableViewStyle)style {
    if (self = [super initWithStyle:style]) {
        self.title = @"按会员等级查看";
        _levels = [WXSettings shared].levels;
        _expandedSections = [NSMutableSet set];
    }
    return self;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    WXUIStylePage(self);
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 60;
    self.tableView.separatorInset = UIEdgeInsetsMake(0, 56, 0, 0);
    if (@available(iOS 15.0, *)) self.tableView.sectionHeaderTopPadding = 10;
    self.navigationController.navigationBar.tintColor = WXSettingsBrandColor();
    [self reloadGroups];
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self reloadGroups];
}
- (void)reloadGroups {
    self.title = @"按会员等级查看";
    WXSettings *settings = [WXSettings shared];
    WXPointsStore *store = [WXPointsStore sharedStore];
    self.levels = settings.levels;
    NSMutableDictionary *groups = [NSMutableDictionary dictionary];
    for (NSString *wxid in [store allWxidsSortedByPoints]) {
        NSNumber *threshold = [settings levelForMeters:[store metersForWxid:wxid]][@"min"];
        if (!threshold) continue;
        if (!groups[threshold]) groups[threshold] = [NSMutableArray array];
        [groups[threshold] addObject:wxid];
    }
    self.groups = groups;
    self.freightBalances = [WXFreightStore.shared balancesAt:NSDate.date];
    [self.tableView reloadData];
    [self.tableView layoutIfNeeded];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return self.levels.count; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    // Row 0 始终为该等级的彩色卡片头（点它展开/收纳客户与福利通知）
    if (![self.expandedSections containsObject:@(section)]) return 1;
    return 2 + self.groups[self.levels[section][@"min"]].count;
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)path {
    NSDictionary *level = self.levels[path.section];
    UIColor *tierColor = WXTierCardColorForLevel(level, path.section);
    if (path.row == 0) {
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"tier-banner"] ?:
            [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"tier-banner"];
        BOOL open = [self.expandedSections containsObject:@(path.section)];
        NSUInteger count = self.groups[level[@"min"]].count;
        NSInteger minM = [level[@"min"] integerValue];
        cell.backgroundColor = tierColor;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        UIImageSymbolConfiguration *symCfg = [UIImageSymbolConfiguration configurationWithPointSize:18 weight:UIImageSymbolWeightSemibold];
        cell.imageView.image = [[UIImage systemImageNamed:WXTierSymbolForLevel(level, path.section) withConfiguration:symCfg]
                                imageWithTintColor:[UIColor whiteColor] renderingMode:UIImageRenderingModeAlwaysOriginal];
        cell.textLabel.text = [NSString stringWithFormat:@"%@  ·  %lu 人", level[@"name"] ?: @"会员", (unsigned long)count];
        cell.textLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightBold];
        cell.textLabel.textColor = [UIColor whiteColor];
        cell.detailTextLabel.text = [NSString stringWithFormat:@"满 %ld 米达标 · %@", (long)minM, open ? @"点击收起客户" : @"点击展开查看客户与福利"];
        cell.detailTextLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
        cell.detailTextLabel.textColor = [[UIColor whiteColor] colorWithAlphaComponent:0.86];
        UIImageView *chev = [[UIImageView alloc] initWithImage:[[UIImage systemImageNamed:(open ? @"chevron.up.circle.fill" : @"chevron.down.circle.fill")
            withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:18 weight:UIImageSymbolWeightMedium]]
            imageWithTintColor:[[UIColor whiteColor] colorWithAlphaComponent:0.90] renderingMode:UIImageRenderingModeAlwaysOriginal]];
        cell.accessoryView = chev;
        cell.accessoryType = UITableViewCellAccessoryNone;
        return cell;
    }
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"tier-customer"] ?:
        [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"tier-customer"];
    WXUIStyleCell(cell);
    cell.accessoryView = nil;
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    cell.selectionStyle = UITableViewCellSelectionStyleDefault;
    cell.textLabel.textColor = [UIColor labelColor];
    cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
    cell.textLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    cell.detailTextLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    cell.textLabel.numberOfLines = cell.detailTextLabel.numberOfLines = 0;
    if (path.row == 1) {
        cell.imageView.image = WXSettingsRowIcon(@"megaphone.fill", tierColor);
        cell.textLabel.text = @"本月福利通知";
        cell.detailTextLabel.text = [level[@"monthlyBenefit"] length] ? @"编辑或复制该等级通知" : @"尚未填写";
        return cell;
    }
    NSString *wxid = self.groups[level[@"min"]][path.row - 2];
    WXPointsStore *store = [WXPointsStore sharedStore];
    cell.imageView.image = WXSettingsRowIcon(@"person.fill", tierColor);
    cell.textLabel.text = [store aliasForWxid:wxid];
    NSString *freight = self.freightBalances ? [NSString stringWithFormat:@"%@ 元",
        [WXFreightStore amountFromCents:[self.freightBalances[wxid] integerValue]]] : @"暂不可读";
    cell.detailTextLabel.text = [NSString stringWithFormat:@"累计采购 %ld 米 · %ld 积分\n运费补贴 %@",
        (long)[store metersForWxid:wxid], (long)[store pointsForWxid:wxid], freight];
    return cell;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)path {
    [tableView deselectRowAtIndexPath:path animated:YES];
    if (path.row == 0) {
        NSNumber *sec = @(path.section);
        if ([self.expandedSections containsObject:sec]) [self.expandedSections removeObject:sec];
        else [self.expandedSections addObject:sec];
        [tableView reloadSections:[NSIndexSet indexSetWithIndex:(NSUInteger)path.section] withRowAnimation:UITableViewRowAnimationAutomatic];
        return;
    }
    NSDictionary *level = self.levels[path.section];
    if (path.row >= 2) {
        [self.navigationController pushViewController:[[WXMemberCustomerVC alloc]
            initWithWxid:self.groups[level[@"min"]][path.row - 2]] animated:YES];
        return;
    }
    NSString *message = level[@"monthlyBenefit"] ?: @"";
    UIAlertController *actions = [WXMemberUI alertControllerWithTitle:@"本月福利通知"
        message:level[@"name"] preferredStyle:UIAlertControllerStyleAlert];
    [actions addAction:[UIAlertAction actionWithTitle:@"编辑通知" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        WXTextEditorVC *editor = [WXTextEditorVC new];
        editor.editorTitle = @"本月福利通知";
        editor.initialText = message;
        editor.tips = @"复制后可到微信的群发助手，自行选择该等级的客户发送。";
        editor.saveValidatedText = ^BOOL(NSString *text) {
            WXSettings *settings = [WXSettings shared];
            NSMutableArray *updated = [settings.levels mutableCopy];
            NSUInteger index = [updated indexOfObjectPassingTest:^BOOL(NSDictionary *item, NSUInteger i, BOOL *stop) {
                return [item[@"min"] isEqual:level[@"min"]] && [item[@"name"] isEqual:level[@"name"]];
            }];
            if (index == NSNotFound) return NO;
            NSMutableDictionary *draft = [updated[index] mutableCopy];
            draft[@"monthlyBenefit"] = text ?: @"";
            updated[index] = draft;
            return [settings saveMemberLevels:updated];
        };
        [self.navigationController pushViewController:editor animated:YES];
    }]];
    UIAlertAction *copy = [UIAlertAction actionWithTitle:@"复制通知" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        UIPasteboard.generalPasteboard.string = message;
        [[[UINotificationFeedbackGenerator alloc] init] notificationOccurred:UINotificationFeedbackTypeSuccess];
    }];
    copy.enabled = [message stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length > 0;
    [actions addAction:copy];
    [actions addAction:[UIAlertAction actionWithTitle:@"关闭" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:actions animated:YES completion:nil];
}
@end

@interface WXMemberLevelEditor : UIViewController
@property (nonatomic, copy) NSDictionary *level;
@property (nonatomic, copy) BOOL (^saveLevel)(NSDictionary *);
@property (nonatomic, copy) NSString *(^impactForLevel)(NSDictionary *);
@property (nonatomic, copy) BOOL (^deleteLevel)(void);
@property (nonatomic, strong) UITextField *name;
@property (nonatomic, strong) UITextField *threshold;
@property (nonatomic, strong) UITextView *benefit;
@property (nonatomic, strong) UITextView *upgrade;
@property (nonatomic, strong) UIScrollView *form;
@end

@implementation WXMemberLevelEditor
- (void)viewDidLoad {
    [super viewDidLoad];
    WXUIStylePage(self);
    self.title = self.level ? @"编辑等级" : @"添加等级";
    self.view.backgroundColor = WXUIBackground();
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"保存"
        style:UIBarButtonItemStyleDone target:self action:@selector(save)];
    self.name = [self field:self.level[@"name"] label:@"等级名称"];
    self.threshold = [self field:[self.level[@"min"] stringValue] ?: @"0" label:@"升级门槛（米）"];
    self.threshold.keyboardType = UIKeyboardTypeNumberPad;
    self.benefit = [self text:self.level[@"benefit"] label:@"当前会员福利"];
    self.upgrade = [self text:self.level[@"upgradeBenefit"] label:@"升级后可享文案"];
    UILabel *hint = [UILabel new];
    hint.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    hint.adjustsFontForContentSizeCategory = YES;
    hint.textColor = UIColor.secondaryLabelColor;
    hint.numberOfLines = 0;
    hint.text = @"升级预告留空时，沿用当前会员福利。调整门槛后，现有会员会按新门槛重新判级。";
    UIImageView *icon = [[UIImageView alloc] initWithImage:WXUISymbol(@"crown.fill", 24, UIImageSymbolWeightMedium)];
    icon.tintColor = WXUIHonor();
    icon.backgroundColor = [WXUIHonor() colorWithAlphaComponent:0.14];
    icon.contentMode = UIViewContentModeCenter;
    icon.layer.cornerRadius = 14.0;
    [icon.widthAnchor constraintEqualToConstant:44].active = YES;
    [icon.heightAnchor constraintEqualToConstant:44].active = YES;
    UILabel *levelName = WXUILabel(self.level[@"name"] ?: @"新会员等级", UIFontTextStyleTitle3, UIColor.labelColor);
    levelName.font = WXUIFont(20.0, UIFontWeightBold);
    UILabel *rule = WXUILabel(@"累计采购米数决定会员等级", UIFontTextStyleFootnote, UIColor.secondaryLabelColor);
    UIView *hero = WXUICardWithContent(WXUIStack(@[
        WXUIStack(@[icon, WXUIStack(@[levelName, rule], UILayoutConstraintAxisVertical, 4)], UILayoutConstraintAxisHorizontal, 12)
    ], UILayoutConstraintAxisVertical, 6), nil, 16);
    UIView *basics = WXUICardWithContent(WXUIStack(@[
        [WXMemberUI formInputFieldContainerWithTitle:@"等级名称" required:YES field:self.name],
        [WXMemberUI formInputFieldContainerWithTitle:@"升级门槛（米）" required:YES field:self.threshold]
    ], UILayoutConstraintAxisVertical, 12), nil, 16);
    UIView *benefits = WXUICardWithContent(WXUIStack(@[
        [WXMemberUI formInputFieldContainerWithTitle:@"当前会员福利" required:NO field:self.benefit],
        [WXMemberUI formInputFieldContainerWithTitle:@"升级后可享文案" required:NO field:self.upgrade]
    ], UILayoutConstraintAxisVertical, 12), nil, 16);
    UIButton *save = WXUIAction(@"保存等级", @"checkmark", YES);
    [save addTarget:self action:@selector(save) forControlEvents:UIControlEventTouchUpInside];
    UIStackView *stack = WXUIStack(@[hero, WXUISectionHeader(@"基础设置"), basics, WXUISectionHeader(@"会员福利"),
        benefits, WXUICardWithContent(hint, WXUIAccentSurface(), 14), save], UILayoutConstraintAxisVertical, 12);
    if (self.deleteLevel) {
        UIButton *delete = [UIButton buttonWithType:UIButtonTypeSystem];
        [delete setTitle:@"删除此等级" forState:UIControlStateNormal];
        [delete setTitleColor:WXUIDangerColor() forState:UIControlStateNormal];
        [delete.heightAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
        [delete addTarget:self action:@selector(confirmDelete) forControlEvents:UIControlEventTouchUpInside];
        [stack addArrangedSubview:delete];
    }
    self.form = WXUIInstallForm(self, stack);
}
- (UILabel *)label:(NSString *)text {
    UILabel *label = [UILabel new];
    label.text = text;
    label.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    label.adjustsFontForContentSizeCategory = YES;
    label.numberOfLines = 0;
    return label;
}
- (UITextField *)field:(NSString *)text label:(NSString *)label {
    UITextField *field = [WXMemberUI styledTextFieldWithPlaceholder:@""];
    field.text = text;
    field.accessibilityLabel = label;
    return field;
}
- (UITextView *)text:(NSString *)text label:(NSString *)label {
    UITextView *view = [UITextView new];
    view.text = text;
    view.accessibilityLabel = label;
    view.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    view.adjustsFontForContentSizeCategory = YES;
    view.layer.cornerCurve = kCACornerCurveContinuous;
    view.layer.cornerRadius = 14;
    view.backgroundColor = WXUISecondarySurface();
    view.textContainerInset = UIEdgeInsetsMake(12, 12, 12, 12);
    [view.heightAnchor constraintEqualToConstant:112].active = YES;
    return view;
}
- (void)showIssue {
    UIAlertController *alert = [WXMemberUI alertControllerWithTitle:@"未能保存等级"
        message:@"请填写等级名称和有效的米数门槛。门槛不能重复，并需保留一个 0 米基础等级。"
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"返回编辑" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}
- (void)save {
    NSString *name = [self.name.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSString *threshold = self.threshold.text ?: @"";
    BOOL valid = [threshold rangeOfString:@"^[0-9]{1,9}$" options:NSRegularExpressionSearch].location != NSNotFound;
    if (!valid || !name.length || !self.saveLevel) { [self showIssue]; return; }
    NSDictionary *draft = @{@"min":@(threshold.integerValue), @"name":name,
        @"benefit":self.benefit.text ?: @"", @"upgradeBenefit":self.upgrade.text ?: @""};
    NSString *impact = self.impactForLevel ? self.impactForLevel(draft) : nil;
    if (!impact) { [self showIssue]; return; }
    UIAlertController *confirm = [WXMemberUI alertControllerWithTitle:@"确认保存等级" message:impact
        preferredStyle:UIAlertControllerStyleAlert];
    [confirm addAction:[UIAlertAction actionWithTitle:@"继续编辑" style:UIAlertActionStyleCancel handler:nil]];
    [confirm addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        if (self.saveLevel(draft)) [self.navigationController popViewControllerAnimated:YES];
        else dispatch_async(dispatch_get_main_queue(), ^{ [self showIssue]; });
    }]];
    [self presentViewController:confirm animated:YES completion:nil];
}
- (void)confirmDelete {
    UIAlertController *confirm = [WXMemberUI alertControllerWithTitle:@"删除此等级？"
        message:@"符合该等级的会员会按剩余门槛重新判级。"
        preferredStyle:UIAlertControllerStyleAlert];
    [confirm addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [confirm addAction:[UIAlertAction actionWithTitle:@"确认删除" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        if (self.deleteLevel && self.deleteLevel()) [self.navigationController popViewControllerAnimated:YES];
        else dispatch_async(dispatch_get_main_queue(), ^{ [self showIssue]; });
    }]];
    [self presentViewController:confirm animated:YES completion:nil];
}
@end

@interface WXSettingsVC () <UISearchResultsUpdating, UIDocumentPickerDelegate>
@property (nonatomic, copy) NSDictionary<NSString *, NSNumber *> *listFreightBalances;
@property (nonatomic, copy) NSDictionary<NSString *, NSDictionary<NSString *, NSNumber *> *> *listMonthlyBreakdown;
@property (nonatomic, assign) NSInteger customerFilterMode; // 0 全部, 1 本月开单, 2 有运费余额
@property (nonatomic, assign) NSInteger customerSortMode;   // 0 积分, 1 累计米数, 2 本月采购, 3 运费余额
@property (nonatomic, assign) BOOL focusSearchOnAppear;
@property (nonatomic, strong) NSArray<NSString *> *sections;
@property (nonatomic, strong) NSMutableSet<NSNumber *> *collapsed;
@property (nonatomic, strong) WXSettings *cfg;
@property (nonatomic, strong) NSArray<NSDictionary *> *logs;
@property (nonatomic, strong) NSArray<NSString *> *customers;   // 客户管理列表（wxid）
@property (nonatomic, assign) BOOL customersOnly;
@property (nonatomic, strong) UILabel *customerEmptyLabel;
@property (nonatomic, copy) NSArray<NSString *> *visibleSettingsSections;
@property (nonatomic, copy) NSString *settingsTitle;
@property (nonatomic, assign) NSUInteger logPageLimit;
@end

static UIColor *WXSettingsBrandColor(void) {
    return WXUIAccent();
}

static UIImage *WXSettingsRowIcon(NSString *symbol, UIColor *tint) {
    return WXUIIconBadge(symbol, tint);
}

static UIColor *WXTierColorForLevelName(NSString *name) {
    NSString *n = name ?: @"";
    if ([n containsString:@"至尊"] || [n containsString:@"VIP"] || [n containsString:@"皇冠"]) {
        return WXUIHonor();
    }
    if ([n containsString:@"钻"]) {
        return WXUIBlueColor();
    }
    if ([n containsString:@"金"]) {
        return [UIColor colorWithRed:0.85 green:0.62 blue:0.08 alpha:1.0];
    }
    if ([n containsString:@"银"]) {
        return [UIColor colorWithRed:0.56 green:0.60 blue:0.66 alpha:1.0];
    }
    return [UIColor systemGray3Color];
}

#pragma mark - 客户列表自布局 Cell

@interface WXCustomerRowCell : UITableViewCell
@property (nonatomic, strong) UILabel *avatarLabel;
@property (nonatomic, strong) UILabel *nameLabel;
@property (nonatomic, strong) UILabel *tierLabel;
@property (nonatomic, strong) UIView *tierPill;
@property (nonatomic, strong) UILabel *detailLabel;
@property (nonatomic, strong) UILabel *metersValueLabel;
@property (nonatomic, strong) UILabel *pointsValueLabel;
@property (nonatomic, strong) UILabel *freightValueLabel;
@property (nonatomic, strong) UIButton *manageButton;
- (void)configureName:(NSString *)name level:(NSString *)level detail:(NSString *)detail tierColor:(UIColor *)tierColor
               meters:(NSInteger)meters points:(NSInteger)points freight:(NSString *)freight;
@end

@implementation WXCustomerRowCell

static UIView *WXCustomerCellMetricItem(NSString *caption, UILabel **outValueLabel) {
    UILabel *cap = [UILabel new];
    cap.text = caption;
    cap.font = WXUIFont(11.0, UIFontWeightMedium);
    cap.textColor = UIColor.secondaryLabelColor;
    cap.numberOfLines = 1;

    UILabel *val = [UILabel new];
    val.font = [UIFont monospacedDigitSystemFontOfSize:13.5 weight:UIFontWeightSemibold];
    val.textColor = UIColor.labelColor;
    val.numberOfLines = 1;
    val.adjustsFontSizeToFitWidth = YES;
    val.minimumScaleFactor = 0.72;
    val.allowsDefaultTighteningForTruncation = YES;
    val.lineBreakMode = NSLineBreakByClipping;
    if (outValueLabel) *outValueLabel = val;

    return WXUIStack(@[cap, val], UILayoutConstraintAxisVertical, 2.0);
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    if (self = [super initWithStyle:style reuseIdentifier:reuseIdentifier]) {
        self.backgroundColor = WXUISurface();
        _avatarLabel = [UILabel new];
        _avatarLabel.translatesAutoresizingMaskIntoConstraints = NO;
        _avatarLabel.font = WXUIFont(16.0, UIFontWeightBold);
        _avatarLabel.textAlignment = NSTextAlignmentCenter;
        _avatarLabel.layer.cornerCurve = kCACornerCurveContinuous;
        _avatarLabel.layer.cornerRadius = 12.0;
        _avatarLabel.clipsToBounds = YES;
        [_avatarLabel.widthAnchor constraintEqualToConstant:40.0].active = YES;
        [_avatarLabel.heightAnchor constraintEqualToConstant:40.0].active = YES;

        _nameLabel = [UILabel new];
        _nameLabel.font = WXUIFont(16.0, UIFontWeightSemibold);
        _nameLabel.adjustsFontForContentSizeCategory = YES;
        _nameLabel.textColor = UIColor.labelColor;
        _nameLabel.numberOfLines = 1;
        _nameLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        [_nameLabel setContentHuggingPriority:UILayoutPriorityDefaultHigh forAxis:UILayoutConstraintAxisHorizontal];
        [_nameLabel setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];

        UILabel *tLbl = nil;
        _tierPill = WXUIStatusPill(@"普通会员", nil, WXUIHonor(), [WXUIHonor() colorWithAlphaComponent:0.14], &tLbl, NULL);
        _tierLabel = tLbl;

        UIView *titleSpacer = [UIView new];
        [titleSpacer setContentHuggingPriority:UILayoutPriorityFittingSizeLevel forAxis:UILayoutConstraintAxisHorizontal];
        [titleSpacer setContentCompressionResistancePriority:UILayoutPriorityFittingSizeLevel forAxis:UILayoutConstraintAxisHorizontal];

        UIStackView *titleRow = WXUIStack(@[_nameLabel, _tierPill, titleSpacer], UILayoutConstraintAxisHorizontal, 7.0);
        titleRow.alignment = UIStackViewAlignmentCenter;

        _detailLabel = [UILabel new];
        _detailLabel.font = WXUIFont(12.0, UIFontWeightRegular);
        _detailLabel.adjustsFontForContentSizeCategory = YES;
        _detailLabel.textColor = UIColor.secondaryLabelColor;
        _detailLabel.numberOfLines = 1;
        _detailLabel.lineBreakMode = NSLineBreakByTruncatingTail;

        UIStackView *headInfo = WXUIStack(@[titleRow, _detailLabel], UILayoutConstraintAxisVertical, 3.0);
        UIStackView *topRow = WXUIStack(@[_avatarLabel, headInfo], UILayoutConstraintAxisHorizontal, 11.0);
        topRow.alignment = UIStackViewAlignmentCenter;

        UILabel *mVal = nil, *pVal = nil, *fVal = nil;
        UIView *mCol = WXCustomerCellMetricItem(@"累计采购", &mVal);
        UIView *pCol = WXCustomerCellMetricItem(@"可用积分", &pVal);
        UIView *fCol = WXCustomerCellMetricItem(@"运费补贴", &fVal);
        _metersValueLabel = mVal;
        _pointsValueLabel = pVal;
        _freightValueLabel = fVal;

        UIStackView *metricsRow = WXUIStack(@[mCol, pCol, fCol], UILayoutConstraintAxisHorizontal, 8.0);
        metricsRow.distribution = UIStackViewDistributionFillEqually;
        UIView *metricsStrip = [UIView new];
        metricsStrip.backgroundColor = WXUISecondarySurface();
        metricsStrip.layer.cornerCurve = kCACornerCurveContinuous;
        metricsStrip.layer.cornerRadius = 11.0;
        metricsRow.translatesAutoresizingMaskIntoConstraints = NO;
        [metricsStrip addSubview:metricsRow];
        [NSLayoutConstraint activateConstraints:@[
            [metricsRow.leadingAnchor constraintEqualToAnchor:metricsStrip.leadingAnchor constant:10.0],
            [metricsRow.trailingAnchor constraintEqualToAnchor:metricsStrip.trailingAnchor constant:-10.0],
            [metricsRow.topAnchor constraintEqualToAnchor:metricsStrip.topAnchor constant:7.0],
            [metricsRow.bottomAnchor constraintEqualToAnchor:metricsStrip.bottomAnchor constant:-7.0],
        ]];

        UIStackView *outer = WXUIStack(@[topRow, metricsStrip], UILayoutConstraintAxisVertical, 9.0);
        outer.translatesAutoresizingMaskIntoConstraints = NO;
        [self.contentView addSubview:outer];

        _manageButton = [UIButton buttonWithType:UIButtonTypeSystem];
        _manageButton.titleLabel.font = WXUIFont(13.0, UIFontWeightSemibold);
        _manageButton.titleLabel.adjustsFontForContentSizeCategory = YES;
        _manageButton.tintColor = WXUIAccent();
        _manageButton.backgroundColor = WXUIAccentSurface();
        _manageButton.layer.cornerCurve = kCACornerCurveContinuous;
        _manageButton.layer.cornerRadius = 12.0;
        _manageButton.frame = CGRectMake(0, 0, 50, 36);
        [_manageButton setTitle:@"管理" forState:UIControlStateNormal];

        [NSLayoutConstraint activateConstraints:@[
            [outer.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:14.0],
            [outer.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-8.0],
            [outer.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:12.0],
            [outer.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor constant:-12.0],
        ]];
    }
    return self;
}

- (void)configureName:(NSString *)name level:(NSString *)level detail:(NSString *)detail tierColor:(UIColor *)tierColor
               meters:(NSInteger)meters points:(NSInteger)points freight:(NSString *)freight {
    self.avatarLabel.text = WXUIFirstCharacter(name, @"会");
    UIColor *tc = tierColor ?: WXUIAccent();
    self.avatarLabel.textColor = WXUIAccent();
    self.avatarLabel.backgroundColor = WXUIAccentSurface();
    self.nameLabel.text = name;
    self.tierLabel.text = level ?: @"普通会员";
    self.tierLabel.textColor = tc;
    self.tierPill.backgroundColor = [tc colorWithAlphaComponent:0.14];
    self.detailLabel.text = detail;
    self.detailLabel.hidden = (detail.length == 0 || [detail isEqualToString:@"无标签"]);

    static NSNumberFormatter *fmt;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        fmt = [NSNumberFormatter new];
        fmt.numberStyle = NSNumberFormatterDecimalStyle;
    });
    self.metersValueLabel.text = [NSString stringWithFormat:@"%@ 米", [fmt stringFromNumber:@(meters)] ?: @"0"];
    self.pointsValueLabel.text = [NSString stringWithFormat:@"%@ 分", [fmt stringFromNumber:@(points)] ?: @"0"];
    self.pointsValueLabel.textColor = points < 0 ? UIColor.systemRedColor : UIColor.labelColor;
    NSString *fClean = [(freight ?: @"—") stringByReplacingOccurrencesOfString:@" 元" withString:@""];
    if ([fClean isEqualToString:@"暂不可读"] || [fClean isEqualToString:@"—"]) {
        self.freightValueLabel.text = fClean;
        self.freightValueLabel.textColor = UIColor.secondaryLabelColor;
    } else {
        self.freightValueLabel.text = [@"¥" stringByAppendingString:fClean];
        self.freightValueLabel.textColor = ([fClean doubleValue] > 0.0) ? WXUIAccent() : UIColor.labelColor;
    }
}

@end

#pragma mark - 密码保护范围独立页面

@interface WXProtectionScopeVC : UITableViewController
@property (nonatomic, strong) WXSettings *cfg;
@property (nonatomic, copy) void (^onChange)(void);
@end

@implementation WXProtectionScopeVC

- (instancetype)initWithSettings:(WXSettings *)cfg onChange:(void (^)(void))onChange {
    if (self = [super initWithStyle:UITableViewStyleInsetGrouped]) {
        _cfg = cfg;
        _onChange = [onChange copy];
        self.title = @"密码保护范围";
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    WXUIStylePage(self);
    self.tableView.backgroundColor = WXUIBackground();
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 60;
    self.tableView.separatorInset = UIEdgeInsetsMake(0, 56, 0, 0);
    self.tableView.tintColor = WXSettingsBrandColor();
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 1; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return kWXProtectedActions.count; }

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return @"勾选后，执行对应敏感操作前需先验证管理密码（进入后台始终受保护）。";
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"ScopeCell"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"ScopeCell"];
    WXUIStyleCell(cell);
    NSDictionary *action = kWXProtectedActions[indexPath.row];
    NSString *key = action[@"key"];
    BOOL on = [self.cfg.protectedActions[key] boolValue];
    cell.textLabel.text = action[@"name"];
    cell.textLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    cell.detailTextLabel.text = on ? @"已开启密码验证" : @"无需验证密码";
    cell.detailTextLabel.textColor = on ? WXSettingsBrandColor() : [UIColor secondaryLabelColor];
    cell.imageView.image = WXSettingsRowIcon(on ? @"lock.shield.fill" : @"shield", on ? WXSettingsBrandColor() : WXUINeutralColor());
    cell.accessoryType = on ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSDictionary *action = kWXProtectedActions[indexPath.row];
    NSString *key = action[@"key"];
    BOOL on = [self.cfg.protectedActions[key] boolValue];
    NSMutableDictionary *m = [self.cfg.protectedActions mutableCopy] ?: [NSMutableDictionary dictionary];
    m[key] = @(!on);
    self.cfg.protectedActions = m;
    [self.cfg save];
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
    [tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationNone];
    if (self.onChange) self.onChange();
}

@end

#pragma mark - 管理密码设置独立表单页

@interface WXPasswordFormVC : UITableViewController
@property (nonatomic, assign) BOOL isChange;
@property (nonatomic, copy) void (^onSaved)(void);
@property (nonatomic, strong) UITextField *pwdField;
@property (nonatomic, strong) UITextField *confirmField;
@property (nonatomic, strong) UITextField *hintField;
@property (nonatomic, strong) UITextField *questionField;
@property (nonatomic, strong) UITextField *answerField;
@property (nonatomic, assign) BOOL backupEnabled;
@property (nonatomic, copy) NSString *generatedBackupCode;
@end

@implementation WXPasswordFormVC

- (instancetype)initForChange:(BOOL)isChange onSaved:(void (^)(void))onSaved {
    if (self = [super initWithStyle:UITableViewStyleInsetGrouped]) {
        _isChange = isChange;
        _onSaved = [onSaved copy];
        _generatedBackupCode = [WXAppLock generateBackupCode];
        self.title = isChange ? @"修改管理密码" : @"设置管理密码";
    }
    return self;
}

- (UITextField *)makeFieldWithPlaceholder:(NSString *)placeholder secure:(BOOL)secure {
    UITextField *tf = [[UITextField alloc] initWithFrame:CGRectZero];
    tf.translatesAutoresizingMaskIntoConstraints = NO;
    tf.placeholder = placeholder;
    tf.secureTextEntry = secure;
    tf.clearButtonMode = UITextFieldViewModeWhileEditing;
    tf.returnKeyType = UIReturnKeyDone;
    tf.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    return tf;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    WXUIStylePage(self);
    self.tableView.backgroundColor = WXUIBackground();
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 52;
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    self.pwdField = [self makeFieldWithPlaceholder:@"新密码（至少 4 位）" secure:YES];
    self.confirmField = [self makeFieldWithPlaceholder:@"再次输入确认新密码" secure:YES];
    self.hintField = [self makeFieldWithPlaceholder:(self.isChange ? @"密码提示（留空则保留原提示）" : @"密码提示（可选）") secure:NO];
    self.questionField = [self makeFieldWithPlaceholder:@"密保问题（可选，如：第一笔客户是谁）" secure:NO];
    self.answerField = [self makeFieldWithPlaceholder:@"密保答案（填写问题后必填）" secure:NO];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"保存"
        style:UIBarButtonItemStyleDone target:self action:@selector(saveAction)];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 2; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return section == 0 ? 3 : (self.backupEnabled ? 4 : 3);
}
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return section == 0 ? @"管理密码" : @"自助找回（推荐填写）";
}
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return section == 0
        ? @"密码采用 SHA-256 + 随机盐值哈希存储，不保存明文。"
        : @"设置密保问题或备用码后，忘记密码时可直接在登录弹窗自助重置。";
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    WXUIStyleCell(cell);
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    UITextField *field = nil;
    if (indexPath.section == 0) {
        field = @[self.pwdField, self.confirmField, self.hintField][indexPath.row];
    } else if (indexPath.row < 2) {
        field = @[self.questionField, self.answerField][indexPath.row];
    } else if (indexPath.row == 2) {
        cell.textLabel.text = @"启用备用找回码";
        cell.detailTextLabel.text = self.backupEnabled ? @"已生成，保存时请抄写留存" : @"开启后生成 12 位一次性备用码";
        cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
        UISwitch *sw = [UISwitch new];
        sw.onTintColor = WXUIAccent();
        sw.on = self.backupEnabled;
        [sw addTarget:self action:@selector(toggleBackup:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = sw;
        return cell;
    } else {
        cell.selectionStyle = UITableViewCellSelectionStyleDefault;
        cell.textLabel.text = self.generatedBackupCode;
        cell.textLabel.font = [UIFont monospacedSystemFontOfSize:16 weight:UIFontWeightSemibold];
        cell.textLabel.textColor = WXUIAccent();
        cell.detailTextLabel.text = @"点击可复制备用码，请务必妥善抄写保存";
        cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
        return cell;
    }
    if (field.superview != cell.contentView) {
        [field removeFromSuperview];
        [cell.contentView addSubview:field];
        [NSLayoutConstraint activateConstraints:@[
            [field.leadingAnchor constraintEqualToAnchor:cell.contentView.leadingAnchor constant:16],
            [field.trailingAnchor constraintEqualToAnchor:cell.contentView.trailingAnchor constant:-16],
            [field.topAnchor constraintEqualToAnchor:cell.contentView.topAnchor constant:12],
            [field.bottomAnchor constraintEqualToAnchor:cell.contentView.bottomAnchor constant:-12],
        ]];
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 1 && indexPath.row == 3) {
        [UIPasteboard.generalPasteboard setItems:@[@{@"public.utf8-plain-text": self.generatedBackupCode}]
            options:@{UIPasteboardOptionLocalOnly: @YES}];
        [[[UINotificationFeedbackGenerator alloc] init] notificationOccurred:UINotificationFeedbackTypeSuccess];
        UIAlertController *ok = [WXMemberUI alertControllerWithTitle:@"已复制备用码"
            message:self.generatedBackupCode preferredStyle:UIAlertControllerStyleAlert];
        [ok addAction:[UIAlertAction actionWithTitle:@"知道了" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:ok animated:YES completion:nil];
    }
}

- (void)toggleBackup:(UISwitch *)sw {
    self.backupEnabled = sw.on;
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
    [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:1] withRowAnimation:UITableViewRowAnimationAutomatic];
}

- (void)showError:(NSString *)msg {
    [[[UINotificationFeedbackGenerator alloc] init] notificationOccurred:UINotificationFeedbackTypeError];
    UIAlertController *ac = [WXMemberUI alertControllerWithTitle:@"提示" message:msg preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"知道了" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)saveAction {
    NSString *p1 = self.pwdField.text ?: @"";
    NSString *p2 = self.confirmField.text ?: @"";
    if (p1.length < 4) { [self showError:@"密码至少 4 位"]; return; }
    if (![p1 isEqualToString:p2]) { [self showError:@"两次输入的密码不一致"]; return; }
    NSCharacterSet *ws = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    NSString *q = [self.questionField.text stringByTrimmingCharactersInSet:ws] ?: @"";
    NSString *ans = [self.answerField.text stringByTrimmingCharactersInSet:ws] ?: @"";
    if (q.length > 0 && ans.length == 0) { [self showError:@"填写密保问题后必须填写密保答案"]; return; }
    if (q.length == 0 && ans.length > 0) { [self showError:@"填写密保答案时必须填写密保问题"]; return; }

    WXAppLock *lock = [WXAppLock shared];
    NSString *hint = [self.hintField.text stringByTrimmingCharactersInSet:ws] ?: @"";
    NSString *backup = self.backupEnabled ? self.generatedBackupCode : nil;
    [lock updatePassword:p1
                    hint:hint
        securityQuestion:q
          securityAnswer:ans
              backupCode:backup
      preserveUnmodified:self.isChange];
    [[[UINotificationFeedbackGenerator alloc] init] notificationOccurred:UINotificationFeedbackTypeSuccess];
    if (self.onSaved) self.onSaved();

    NSString *doneMsg = self.backupEnabled
        ? [NSString stringWithFormat:@"管理密码已保存。\n\n备用码：%@\n请务必抄写保存！", self.generatedBackupCode]
        : @"管理密码已保存";
    UIAlertController *ac = [WXMemberUI alertControllerWithTitle:@"保存成功" message:doneMsg preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"完成" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [self.navigationController popViewControllerAnimated:YES];
    }]];
    [self presentViewController:ac animated:YES completion:nil];
}

@end

@interface WXSettingsVC ()
@property (nonatomic, strong) NSMutableArray<NSString *> *displayOrder; // 板块显示顺序（标题）
@property (nonatomic, strong) NSMutableArray<NSDictionary *> *editingBlocks; // 文案块编辑临时副本
@property (nonatomic, assign) BOOL editingBlocksIsAdd;
- (NSArray<NSString *> *)customerList;
- (void)presentPasswordEditorForChange:(BOOL)isChange;
- (void)requirePasswordForAction:(NSString *)actionKey then:(void (^)(void))block;
- (void)editPasswordProtection;
- (void)restoreDefaultTemplates;
- (void)clearLogsAction;
- (void)editCustomerAtIndex:(NSUInteger)index;
- (void)editCustomerForWxid:(NSString *)wxid;
- (NSInteger)realSectionForDisplay:(NSInteger)display;
- (void)openBlocksEditor;
- (void)openSectionOrderEditor;
- (void)presentBlocksEditorForAdd:(BOOL)isAdd;
- (void)openTemplateLibrary;
- (void)syncRankBlocks;
- (NSString *)templateDetailForText:(NSString *)tpl;
- (void)exportSnapshot;
- (void)showExtensions;
- (void)showBridgeTips;
- (void)showRuntimeDiag;
- (void)showLedgerAtIndex:(NSUInteger)index;
+ (UIViewController *)editorForTitle:(NSString *)title sections:(NSArray<NSString *> *)sections;
@end

@interface WXFreightSettingsVC : UITableViewController
@end

@implementation WXFreightSettingsVC

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    WXUIFitTableHeader(self.tableView);
}

- (void)viewDidLoad {
    [super viewDidLoad];
    WXUIStylePage(self);
    self.title = @"运费补贴管理";
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 56;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self refreshOverview];
    [self.tableView reloadData];
}

- (void)refreshOverview {
    NSDictionary *overview = [WXFreightStore.shared overviewAt:NSDate.date];
    NSString *(^numStr)(NSString *) = ^NSString *(NSString *key) {
        return overview ? [WXFreightStore amountFromCents:[overview[key] integerValue]] : @"—";
    };
    WXUIBentoMetricView *balanceHero = [[WXUIBentoMetricView alloc] initWithTitle:@"运费补贴总余额" symbol:@"truck.box.fill" tint:WXUIAccent()];
    [balanceHero setValue:numStr(@"balance") unit:(overview ? @"元" : @"") accentColor:UIColor.labelColor fontSize:30.0];
    UILabel *custCnt = WXUILabel(overview ? [NSString stringWithFormat:@"%@ 位客户有可用余额", overview[@"customers"]] : @"稍后返回重试",
        UIFontTextStyleFootnote, UIColor.secondaryLabelColor);

    UIView *sep = [UIView new];
    sep.backgroundColor = WXUISeparator();
    [sep.heightAnchor constraintEqualToConstant:0.5].active = YES;

    WXUIBentoMetricView *grantedM = [[WXUIBentoMetricView alloc] initWithTitle:@"本月发放" symbol:@"plus.circle.fill" tint:WXUIAccent()];
    WXUIBentoMetricView *usedM    = [[WXUIBentoMetricView alloc] initWithTitle:@"本月扣除" symbol:@"minus.circle.fill" tint:WXUIBlueColor()];
    WXUIBentoMetricView *expiredM = [[WXUIBentoMetricView alloc] initWithTitle:@"本月过期" symbol:@"hourglass" tint:WXUIHonor()];
    [grantedM setValue:numStr(@"granted") unit:(overview ? @"元" : @"") accentColor:UIColor.labelColor fontSize:17.5];
    [usedM    setValue:numStr(@"used")    unit:(overview ? @"元" : @"") accentColor:UIColor.labelColor fontSize:17.5];
    [expiredM setValue:numStr(@"expired") unit:(overview ? @"元" : @"") accentColor:UIColor.labelColor fontSize:17.5];
    WXUIBentoGridCard *totalsCard = [[WXUIBentoGridCard alloc] initWithMetrics:@[grantedM, usedM, expiredM] title:nil];
    totalsCard.embedded = YES;

    UIView *unified = WXUICardWithContent(WXUIStack(@[balanceHero, custCnt, sep, totalsCard],
        UILayoutConstraintAxisVertical, 10.0), nil, 16.0);
    WXUISetTableHeader(self.tableView, unified);
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return 3; }

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    WXUIStyleCell(cell);
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    if (indexPath.row == 0) {
        cell.accessibilityIdentifier = @"freight-grant-all";
        cell.textLabel.text = @"批量发放 / 扣除运费补贴";
        cell.detailTextLabel.text = @"五选一对象筛选、预览采购退货名单与确认";
        cell.imageView.image = WXUIIconBadge(@"person.2.fill", WXUIAccent());
        return cell;
    }
    if (indexPath.row == 1) {
        cell.textLabel.text = @"默认有效期";
        cell.imageView.image = WXUIIconBadge(@"calendar", WXUIBlueColor());
        NSDate *expiry = [WXFreightStore defaultExpirationFromDate:NSDate.date];
        cell.detailTextLabel.text = expiry
            ? [NSString stringWithFormat:@"%@ 到期", [WXRepCommon formatDate:[expiry dateByAddingTimeInterval:-1]]]
            : @"永久有效";
        return cell;
    }
    NSArray *batches = [[WXFreightStore shared] recentBatches];
    cell.textLabel.text = @"批量操作记录";
    cell.detailTextLabel.text = batches.count
        ? [NSString stringWithFormat:@"已记录 %lu 批 · 随时回看名单与补复制通知", (unsigned long)batches.count]
        : @"完成批量发放或扣除后会归档在这里";
    cell.imageView.image = WXUIIconBadge(@"clock.arrow.circlepath", WXUIHonor());
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.row == 0) { [self enterBatchGrant]; return; }
    if (indexPath.row == 2) {
        [self.navigationController pushViewController:[WXFreightBatchHistoryVC new] animated:YES];
        return;
    }
    UIAlertController *choice = [WXMemberUI alertControllerWithTitle:@"默认有效期"
        message:@"用于新发放和手动退回的补贴。" preferredStyle:UIAlertControllerStyleAlert];
    NSArray *labels = @[@"永久有效", @"本月底到期", @"下月底到期", @"自定义到期日期"];
    NSArray *presets = @[@"permanent", @"month", @"nextMonth", @"custom"];
    for (NSUInteger index = 0; index < presets.count; index++) {
        NSString *preset = presets[index];
        [choice addAction:[UIAlertAction actionWithTitle:labels[index] style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            if ([preset isEqualToString:@"custom"]) {
                dispatch_async(dispatch_get_main_queue(), ^{ [self editExpirationDay]; });
                return;
            }
            [NSUserDefaults.standardUserDefaults setObject:preset forKey:@"WXFreightDefaultExpiration"];
            [self.tableView reloadData];
        }]];
    }
    [choice addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:choice animated:YES completion:nil];
}

- (void)enterBatchGrant {
    WXFreightBatchVC *batchVC = [WXFreightBatchVC new];
    [self.navigationController pushViewController:batchVC animated:YES];
}

- (void)editExpirationDay {
    WXFreightExpiryVC *page = [WXFreightExpiryVC new];
    page.saveDay = ^(NSDate *day) {
        NSUserDefaults *settings = NSUserDefaults.standardUserDefaults;
        [settings setObject:day forKey:@"WXFreightDefaultCustomDay"];
        [settings setObject:@"custom" forKey:@"WXFreightDefaultExpiration"];
    };
    [self.navigationController pushViewController:page animated:YES];
}

@end

@interface WXCommandGuideVC : UITableViewController
@property (nonatomic, copy) NSArray<NSArray<NSArray<NSString *> *> *> *groups;
@end

@implementation WXCommandGuideVC

- (void)viewDidLoad {
    [super viewDidLoad];
    WXUIStylePage(self);
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return self.groups.count; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return self.groups[section].count; }
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return @[@"采购与退货", @"积分与推荐", @"运费补贴", @"查询与管理"][section];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)path {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"command"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"command"];
    WXUIStyleCell(cell);
    NSArray *row = self.groups[path.section][path.row];
    cell.textLabel.text = row[0];
    cell.detailTextLabel.text = row[1];
    cell.textLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    cell.detailTextLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
    cell.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    for (UILabel *label in @[cell.textLabel, cell.detailTextLabel]) {
        label.numberOfLines = 0;
        label.adjustsFontForContentSizeCategory = YES;
    }
    cell.accessibilityHint = @"点按复制指令";
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)path {
    [tableView deselectRowAtIndexPath:path animated:YES];
    UIPasteboard.generalPasteboard.string = self.groups[path.section][path.row][1];
    UIAlertController *notice = [WXMemberUI alertControllerWithTitle:@"已复制指令"
        message:UIPasteboard.generalPasteboard.string preferredStyle:UIAlertControllerStyleAlert];
    [notice addAction:[UIAlertAction actionWithTitle:@"完成" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:notice animated:YES completion:nil];
}

@end

@implementation WXSettingsVC

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    if (self.customersOnly || [self.settingsTitle isEqualToString:@"会员等级"]) WXUIFitTableHeader(self.tableView);
}

- (void)reloadFreightBalances {
    self.listFreightBalances = [[WXFreightStore shared] balancesAt:NSDate.date];
}

+ (void)presentFrom:(UIViewController *)vc {
    if (!vc) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:[WXMemberWorkbenchVC new]];
        nav.modalPresentationStyle = UIModalPresentationFullScreen;
        [vc presentViewController:nav animated:YES completion:nil];
    });
}

+ (UIViewController *)memberLevelsPage {
    return [self editorForTitle:@"会员等级" sections:@[@"会员等级", @"数据概览"]];
}

+ (UIViewController *)freightManagementPage {
    return [[WXFreightSettingsVC alloc] initWithStyle:UITableViewStyleInsetGrouped];
}

+ (UIViewController *)customerNoticePage {
    return [self editorForTitle:@"客户通知" sections:@[@"客户通知", @"自定义展示"]];
}

+ (UIViewController *)managementPageForCustomers:(BOOL)customersOnly {
    if (!customersOnly) {
        NSArray *primary = @[
            [WXSettingsHubItem item:@"常用产品库" detail:@"维护常用产品与默认单价" icon:@"shippingbox" open:^{
                return [WXOrderSheetVCs catalog];
            }],
            [WXSettingsHubItem item:@"订单参数设置" detail:@"确认单抬头、印章与展示字段" icon:@"doc.text" open:^{
                return [WXOrderSheetVCs parameters];
            }],
            [WXSettingsHubItem item:@"客户通知" detail:@"回填开关、通知模板和展示字段" icon:@"text.bubble" open:^{
                return [self customerNoticePage];
            }],
            [WXSettingsHubItem item:@"会员等级" detail:@"晋级门槛、等级分布和会员权益" icon:@"star.circle" open:^{
                return [self memberLevelsPage];
            }],
            [WXSettingsHubItem item:@"运费补贴管理" detail:@"设置本机补贴的默认有效期" icon:@"truck.box" open:^{
                return [self freightManagementPage];
            }],
            [WXSettingsHubItem item:@"记账指令" detail:@"指令前缀、重复确认和回执" icon:@"list.bullet.rectangle" open:^{
                return [self editorForTitle:@"记账指令" sections:@[@"指令设置", @"行为开关"]];
            }],
            [WXSettingsHubItem item:@"复购与 AI 设置" detail:@"跟进规则、话术库、AI 助手与悬浮球" icon:@"sparkles" open:^{
                return [WXRepurchaseSettingsVC settingsHome];
            }]
        ];
        NSArray *support = @[
            [WXSettingsHubItem item:@"数据与安全" detail:@"管理密码、网址、同步密钥和备份" icon:@"lock.shield" open:^{
                return [self editorForTitle:@"数据与安全" sections:@[@"入口与安全", @"数据管理"]];
            }],
            [WXSettingsHubItem item:@"运行诊断" detail:@"操作日志和扩展对接" icon:@"waveform.path.ecg" open:^{
                return [self editorForTitle:@"运行诊断" sections:@[@"数据管理", @"操作日志"]];
            }]
        ];
        WXSettingsHubVC *hub = [[WXSettingsHubVC alloc] initWithTitle:@"会员设置" primary:primary support:support];
        WXSyncService *sync = [WXSyncService sharedService];
        WXSettings *cfg = [WXSettings shared];
        NSDictionary *rep = [sync cachedRepInfo];
        NSString *repName = [rep[@"name"] isKindOfClass:[NSString class]] ? rep[@"name"] : @"";
        NSString *repId = [rep[@"rep_id"] isKindOfClass:[NSString class]] ? rep[@"rep_id"] : (sync.repID ?: @"");
        NSString *identity = sync.hasRepKey
            ? (repName.length && repId.length ? [NSString stringWithFormat:@"%@ · %@", repName, repId]
               : (repName.length ? repName : (repId.length ? repId : @"已配置客服密钥")))
            : @"未配密钥";
        NSUInteger pending = [sync pendingCount];
        BOOL healthy = sync.hasRepKey && pending == 0;
        NSString *statusTxt = !sync.hasRepKey ? @"● 待配置" : (pending > 0 ? [NSString stringWithFormat:@"● 待传 %lu 条", (unsigned long)pending] : @"● 云端正常");

        NSString *sMin = cfg.autoSyncIntervalMinutes <= 0 ? @"已关闭" : [NSString stringWithFormat:@"每 %ld 分钟", (long)cfg.autoSyncIntervalMinutes];
        NSInteger h = cfg.autoResyncIntervalHours;
        NSString *sHr = h <= 0 ? @"校对已关" : (h >= 24 && h % 24 == 0 ? [NSString stringWithFormat:@"校对 每%ld天", (long)(h / 24)] : [NSString stringWithFormat:@"校对 每%ld时", (long)h]);
        BOOL pwdSet = [WXAppLock shared].isPasswordSet;

        UIView *healthCard = [UIView new];
        WXUIStyleCard(healthCard, nil);
        healthCard.clipsToBounds = YES;

        UIImageView *appIcon = [[UIImageView alloc] initWithImage:WXUISymbol(@"crown.fill", 22.0, UIImageSymbolWeightSemibold)];
        appIcon.tintColor = WXUIAccent();
        appIcon.backgroundColor = WXUIAccentSurface();
        appIcon.contentMode = UIViewContentModeCenter;
        appIcon.layer.cornerCurve = kCACornerCurveContinuous;
        appIcon.layer.cornerRadius = 15.0;
        [appIcon.widthAnchor constraintEqualToConstant:48.0].active = YES;
        [appIcon.heightAnchor constraintEqualToConstant:48.0].active = YES;

        UILabel *pluginTitleLbl = WXUILabel(@"微信会员管理插件", UIFontTextStyleHeadline, UIColor.labelColor);
        pluginTitleLbl.font = WXUIFont(17.0, UIFontWeightBold);
        pluginTitleLbl.numberOfLines = 1;
        pluginTitleLbl.adjustsFontSizeToFitWidth = YES;
        pluginTitleLbl.minimumScaleFactor = 0.80;
        UILabel *versionLbl = WXUILabel([NSString stringWithFormat:@"版本 v%@ · %@", kWXPluginVersion, identity],
            UIFontTextStyleFootnote, UIColor.secondaryLabelColor);
        versionLbl.numberOfLines = 1;
        versionLbl.adjustsFontSizeToFitWidth = YES;
        versionLbl.minimumScaleFactor = 0.78;
        versionLbl.lineBreakMode = NSLineBreakByTruncatingTail;
        UIStackView *titleCol = WXUIStack(@[pluginTitleLbl, versionLbl], UILayoutConstraintAxisVertical, 2.0);
        [titleCol setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];

        UIColor *stColor = healthy ? WXUIAccent() : WXUIWarningColor();
        UIColor *stBg = healthy ? WXUIAccentSurface() : [WXUIWarningColor() colorWithAlphaComponent:0.14];
        UIView *stPill = WXUIStatusPill([statusTxt stringByReplacingOccurrencesOfString:@"● " withString:@""],
            stColor, stColor, stBg, NULL, NULL);

        UIStackView *topBar = [[UIStackView alloc] initWithArrangedSubviews:@[appIcon, titleCol, stPill]];
        topBar.axis = UILayoutConstraintAxisHorizontal;
        topBar.alignment = UIStackViewAlignmentCenter;
        topBar.spacing = 12;

        WXUIBentoMetricView *autoCol = [[WXUIBentoMetricView alloc] initWithTitle:@"自动同步" symbol:@"arrow.triangle.2.circlepath" tint:WXUIAccent()];
        [autoCol setValue:sMin unit:@"" accentColor:UIColor.labelColor fontSize:15.0];
        WXUIBentoMetricView *syncCol = [[WXUIBentoMetricView alloc] initWithTitle:sHr symbol:@"icloud.and.arrow.up" tint:WXUIAccent()];
        [syncCol setValue:(pending == 0 ? @"全部已传" : [NSString stringWithFormat:@"待传 %lu 条", (unsigned long)pending])
                     unit:@"" accentColor:UIColor.labelColor fontSize:15.0];
        WXUIBentoMetricView *pwdCol = [[WXUIBentoMetricView alloc] initWithTitle:@"管理密码" symbol:@"lock.shield.fill" tint:WXUIAccent()];
        [pwdCol setValue:(pwdSet ? @"已开启" : @"未设置") unit:@"" accentColor:UIColor.labelColor fontSize:15.0];
        WXUIBentoGridCard *colsCard = [[WXUIBentoGridCard alloc] initWithMetrics:@[autoCol, syncCol, pwdCol] title:nil];
        colsCard.embedded = YES;

        UIView *sep = [UIView new];
        sep.backgroundColor = WXUISeparator();
        [sep.heightAnchor constraintEqualToConstant:0.5].active = YES;

        UILabel *ruleSummary = [UILabel new];
        ruleSummary.text = [NSString stringWithFormat:@"指令前缀 %@ · 下单通知%@ · 支持多手机云端双向汇总",
            cfg.prefix.length ? cfg.prefix : @"#",
            cfg.autoFillNotice ? @"自动回填" : @"手动复制"];
        ruleSummary.font = WXUIFont(12.5, UIFontWeightRegular);
        ruleSummary.adjustsFontForContentSizeCategory = YES;
        ruleSummary.textColor = UIColor.secondaryLabelColor;
        ruleSummary.numberOfLines = 0;

        UIStackView *cardStack = [[UIStackView alloc] initWithArrangedSubviews:@[topBar, colsCard, sep, ruleSummary]];
        cardStack.translatesAutoresizingMaskIntoConstraints = NO;
        cardStack.axis = UILayoutConstraintAxisVertical;
        cardStack.spacing = 10;
        [healthCard addSubview:cardStack];
        [NSLayoutConstraint activateConstraints:@[
            [cardStack.topAnchor constraintEqualToAnchor:healthCard.topAnchor constant:16],
            [cardStack.leadingAnchor constraintEqualToAnchor:healthCard.leadingAnchor constant:16],
            [cardStack.trailingAnchor constraintEqualToAnchor:healthCard.trailingAnchor constant:-16],
            [cardStack.bottomAnchor constraintEqualToAnchor:healthCard.bottomAnchor constant:-16],
        ]];

        hub.customHeaderView = healthCard;
        hub.primaryHeaderTitle = @"基础配置";
        hub.supportHeaderTitle = @"同步、安全与系统诊断";
        hub.supportFooterText = @"支持手机记账上传与商城兑换/奖励双向拉取；敏感操作受管理密码保护。";
        return hub;
    }
    WXSettingsVC *panel = [[WXSettingsVC alloc] initWithStyle:UITableViewStyleInsetGrouped];
    panel.customersOnly = customersOnly;
    return panel;
}

+ (UIViewController *)customerListPageFocusingSearch:(BOOL)focusSearch {
    WXSettingsVC *panel = [[WXSettingsVC alloc] initWithStyle:UITableViewStyleInsetGrouped];
    panel.customersOnly = YES;
    panel.focusSearchOnAppear = focusSearch;
    return panel;
}

+ (UIViewController *)editorForTitle:(NSString *)title sections:(NSArray<NSString *> *)sections {
    WXSettingsVC *editor = [[self alloc] initWithStyle:UITableViewStyleInsetGrouped];
    editor.settingsTitle = title;
    editor.visibleSettingsSections = sections;
    return editor;
}

- (void)showCommandGuide {
    WXSettings *settings = [WXSettings shared];
    NSString *(^command)(NSString *) = ^NSString *(NSString *text) { return [settings fullCommand:text]; };
    WXCommandGuideVC *guide = [[WXCommandGuideVC alloc] initWithStyle:UITableViewStyleInsetGrouped];
    guide.title = @"常用指令速查";
    guide.groups = @[
        @[@[@"下单", command(@"下单100米")], @[@"退货", command(@"退货50米")],
          @[@"补录退货", command(@"退货50米 2026-12-01")]],
        @[@[@"奖励积分", command(@"积分100分")], @[@"扣回奖励积分", command(@"扣积分100分")],
          @[@"登记推荐", command(@"推荐2")], @[@"兑换扣积分", command(@"兑换200")]],
        @[@[@"发放补贴", command(@"运费补贴50")], @[@"扣除补贴", command(@"运费扣除20")],
          @[@"手动补回", command(@"退回补贴5元")], @[@"查本机运费账户", command(@"运费查询")]],
        @[@[@"查账", command(@"查询")], @[@"打开会员专链", command(@"会员")],
          @[@"客户备注", [NSString stringWithFormat:@"%@ 张老板", command(settings.aliasCommand)]],
          @[@"导出", command(settings.exportCommands.firstObject ?: @"导出")]]
    ];
    guide.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"试指令"
        style:UIBarButtonItemStylePlain target:self action:@selector(tryAccountingCommand)];
    [self.navigationController pushViewController:guide animated:YES];
}

- (void)tryAccountingCommand {
        WXSettings *settings = [WXSettings shared];
        UIViewController *presenter = self.navigationController.topViewController;
        if (!presenter) return;
        UIAlertController *test = [WXMemberUI alertControllerWithTitle:@"试一条指令" message:@"只解析示例，不会写账。"
            preferredStyle:UIAlertControllerStyleAlert];
        [test addTextFieldWithConfigurationHandler:^(UITextField *field) {
            field.placeholder = [settings fullCommand:@"兑换10"];
            field.autocorrectionType = UITextAutocorrectionTypeNo;
        }];
        [test addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [test addAction:[UIAlertAction actionWithTitle:@"查看结果" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            NSString *problem = nil;
            NSDictionary *entry = WXParseAccountingCommand(test.textFields.firstObject.text, settings, &problem);
            NSString *message = entry ? [NSString stringWithFormat:@"积分 %+ld · 拿货 %+ld 米",
                (long)[entry[@"delta"] integerValue], (long)[entry[@"meters"] integerValue]] : problem;
            UIAlertController *answer = [WXMemberUI alertControllerWithTitle:entry ? @"解析成功" : @"请检查指令"
                message:message preferredStyle:UIAlertControllerStyleAlert];
            [answer addAction:[UIAlertAction actionWithTitle:@"完成" style:UIAlertActionStyleCancel handler:nil]];
            dispatch_async(dispatch_get_main_queue(), ^{ [presenter presentViewController:answer animated:YES completion:nil]; });
        }]];
        [presenter presentViewController:test animated:YES completion:nil];
}

+ (void)presentVerifiedFrom:(UIViewController *)vc {
    [self presentVerifiedFrom:vc completion:nil];
}

+ (void)presentFollowUpVerifiedFrom:(UIViewController *)vc {
    if (!vc) return;
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self presentFollowUpVerifiedFrom:vc];
        });
        return;
    }
    [[WXAppLock shared] verifyWithCompletion:^(BOOL ok) {
        if (!ok) return;
        dispatch_async(dispatch_get_main_queue(), ^{
            WXMemberWorkbenchVC *home = [WXMemberWorkbenchVC new];
            UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:home];
            navigation.modalPresentationStyle = UIModalPresentationFullScreen;
            [vc presentViewController:navigation animated:YES completion:^{
                [WXRepurchaseRouter openFollowUpFrom:home];
            }];
        });
    }];
}

+ (void)presentVerifiedFrom:(UIViewController *)vc completion:(void (^)(BOOL shown))completion {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self presentVerifiedFrom:vc completion:completion];
        });
        return;
    }
    if (!vc) { if (completion) completion(NO); return; }
    [[WXAppLock shared] verifyWithCompletion:^(BOOL ok) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (ok) {
                [self presentFrom:vc];
                if (completion) completion(YES);
            } else {
                if (completion) completion(NO);
            }
        });
    }];
}

- (instancetype)initWithStyle:(UITableViewStyle)style {
    if (self = [super initWithStyle:style]) {
        self.cfg = [WXSettings shared];
        self.collapsed = [NSMutableSet set];
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    WXUIStylePage(self);
    self.title = self.customersOnly ? @"客户与账本" : @"会员设置";
    // sections 始终是"真实索引 -> 标题"的固定映射；显示顺序由 displayOrder 决定。
    self.sections = @[@"数据概览", @"入口与安全", @"指令设置", @"客户通知",
                      @"自定义展示", @"会员等级", @"行为开关", @"数据管理",
                      @"客户管理", @"操作日志"];
    // 默认全部收起：进入后台时只显示板块标题，点标题才展开
    if (self.collapsed.count == 0) {
        for (NSInteger i = 0; i < self.sections.count; i++) [self.collapsed addObject:@(i)];
    }
    // 按用户保存的顺序生成显示序列（含兼容缺项补齐）
    NSMutableArray *order = [NSMutableArray array];
    for (NSString *t in (self.cfg.sectionOrder ?: @[])) {
        if ([self.sections containsObject:t] && ![order containsObject:t]) [order addObject:t];
    }
    for (NSString *t in self.sections) if (![order containsObject:t]) [order addObject:t];
    self.displayOrder = order;

    if (self.visibleSettingsSections.count) {
        self.title = self.settingsTitle;
        self.displayOrder = [self.visibleSettingsSections mutableCopy];
        [self.collapsed removeAllObjects];
        if ([self.displayOrder containsObject:@"操作日志"]) [self reloadLogs];
        self.tableView.rowHeight = UITableViewAutomaticDimension;
        self.tableView.estimatedRowHeight = 60;
        self.tableView.separatorInset = UIEdgeInsetsMake(0, 56, 0, 0);
        self.tableView.tintColor = WXSettingsBrandColor();
        self.navigationController.navigationBar.tintColor = WXSettingsBrandColor();
        if (@available(iOS 15.0, *)) {
            self.tableView.sectionHeaderTopPadding = 12;
        }
        return;
    }

    if (self.customersOnly) {
        self.tableView.rowHeight = UITableViewAutomaticDimension;
        self.tableView.estimatedRowHeight = 66;
        self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"按等级"
            style:UIBarButtonItemStylePlain target:self action:@selector(openLevelCustomers)];
        self.displayOrder = [NSMutableArray arrayWithObject:@"客户管理"];
        [self.collapsed removeObject:@8];
        self.definesPresentationContext = YES;
        UISearchController *search = [[UISearchController alloc] initWithSearchResultsController:nil];
        search.searchResultsUpdater = self;
        search.obscuresBackgroundDuringPresentation = NO;
        search.hidesNavigationBarDuringPresentation = NO;
        search.searchBar.placeholder = @"搜索姓名、手机号、标签或识别码";
        self.navigationItem.searchController = search;
        self.navigationItem.hidesSearchBarWhenScrolling = NO;
        UIView *emptyBg = [UIView new];
        UIImageSymbolConfiguration *sym = [UIImageSymbolConfiguration configurationWithPointSize:38 weight:UIImageSymbolWeightLight];
        UIImageView *emptyIcon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"person.crop.circle.badge.plus" withConfiguration:sym]];
        emptyIcon.tag = 8803;
        emptyIcon.tintColor = [UIColor secondaryLabelColor];
        emptyIcon.contentMode = UIViewContentModeScaleAspectFit;

        self.customerEmptyLabel = [UILabel new];
        self.customerEmptyLabel.textAlignment = NSTextAlignmentCenter;
        self.customerEmptyLabel.textColor = [UIColor secondaryLabelColor];
        self.customerEmptyLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
        self.customerEmptyLabel.adjustsFontForContentSizeCategory = YES;
        self.customerEmptyLabel.numberOfLines = 0;

        UIStackView *emptyStack = [[UIStackView alloc] initWithArrangedSubviews:@[emptyIcon, self.customerEmptyLabel]];
        emptyStack.translatesAutoresizingMaskIntoConstraints = NO;
        emptyStack.axis = UILayoutConstraintAxisVertical;
        emptyStack.alignment = UIStackViewAlignmentCenter;
        emptyStack.spacing = 10;
        [emptyBg addSubview:emptyStack];
        [NSLayoutConstraint activateConstraints:@[
            [emptyStack.centerXAnchor constraintEqualToAnchor:emptyBg.centerXAnchor],
            [emptyStack.centerYAnchor constraintEqualToAnchor:emptyBg.centerYAnchor constant:-30],
            [emptyStack.leadingAnchor constraintGreaterThanOrEqualToAnchor:emptyBg.leadingAnchor constant:24],
            [emptyStack.trailingAnchor constraintLessThanOrEqualToAnchor:emptyBg.trailingAnchor constant:-24],
        ]];
        self.tableView.backgroundView = emptyBg;
        return;
    }

    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 58;

    if (self.navigationController.viewControllers.firstObject == self) {
        self.navigationItem.leftBarButtonItem =
            [[UIBarButtonItem alloc] initWithTitle:@"关闭" style:UIBarButtonItemStylePlain
                                            target:self action:@selector(close)];
    }
    // 默认全收起，所以首屏按钮显示"全部展开"
    UIBarButtonItem *collapse =
        [[UIBarButtonItem alloc] initWithTitle:@"全部展开" style:UIBarButtonItemStylePlain
                                        target:self action:@selector(toggleAllSections)];
    UIBarButtonItem *sort =
        [[UIBarButtonItem alloc] initWithTitle:@"排序" style:UIBarButtonItemStylePlain
                                        target:self action:@selector(toggleSort)];
    self.navigationItem.rightBarButtonItems = @[collapse, sort];

    [self reloadLogs];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    if ([self.displayOrder containsObject:@"操作日志"]) [self reloadLogs];
    if ([self.displayOrder containsObject:@"客户管理"]) {
        [self reloadFreightBalances];
        if (self.customersOnly) {
            self.listMonthlyBreakdown = [[WXPointsStore sharedStore] monthlyMeterBreakdownForDate:NSDate.date] ?: @{};
        }
        [self reloadCustomers];
        if (self.customersOnly) [self updateCustomerOverview];
    }
    if ([self.settingsTitle isEqualToString:@"会员等级"]) [self updateLevelOverview];
    [self.tableView reloadData];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (self.customersOnly && self.focusSearchOnAppear) {
        self.focusSearchOnAppear = NO;
        dispatch_async(dispatch_get_main_queue(), ^{
            [self.navigationItem.searchController.searchBar becomeFirstResponder];
        });
    }
}

- (void)updateCustomerOverview {
    NSUInteger count = [WXPointsStore.sharedStore totalCount];
    NSDictionary *month = [WXPointsStore.sharedStore ledgerSummaryForMonth:NSDate.date];
    NSUInteger balances = 0;
    for (NSNumber *amount in self.listFreightBalances.allValues) if (amount.integerValue > 0) balances++;

    WXUIBentoMetricView *totalM = [[WXUIBentoMetricView alloc] initWithTitle:@"全部客户" symbol:@"person.2.fill" tint:WXUIBlueColor()];
    WXUIBentoMetricView *monthM = [[WXUIBentoMetricView alloc] initWithTitle:@"本月开单" symbol:@"flame.fill" tint:WXUIWarningColor()];
    WXUIBentoMetricView *freightM = [[WXUIBentoMetricView alloc] initWithTitle:@"有运费余额" symbol:@"truck.box.fill" tint:WXUIAccent()];
    [totalM setValue:[NSString stringWithFormat:@"%lu", (unsigned long)count] unit:@"人" accentColor:UIColor.labelColor];
    [monthM setValue:[NSString stringWithFormat:@"%@", month[@"monthlyActiveCustomers"] ?: @0] unit:@"人" accentColor:UIColor.labelColor];
    [freightM setValue:(self.listFreightBalances ? [NSString stringWithFormat:@"%lu", (unsigned long)balances] : @"—")
                unit:(self.listFreightBalances ? @"人" : @"") accentColor:UIColor.labelColor];
    WXUIBentoGridCard *card = [[WXUIBentoGridCard alloc] initWithMetrics:@[totalM, monthM, freightM] title:nil];

    __weak typeof(self) weakSelf = self;
    NSArray<NSString *> *filterTitles = @[@"全部", @"本月开单", @"有运费"];
    NSMutableArray<UIView *> *barItems = [NSMutableArray array];
    for (NSUInteger i = 0; i < filterTitles.count; i++) {
        BOOL sel = (self.customerFilterMode == (NSInteger)i);
        UIButton *btn = [WXMemberUI quickChipButtonWithTitle:filterTitles[i] selected:sel];
        if (!sel) btn.backgroundColor = WXUISurface();
        [btn addAction:[UIAction actionWithHandler:^(__kindof UIAction *action) {
            weakSelf.customerFilterMode = (NSInteger)i;
            [weakSelf reloadCustomers];
            [weakSelf updateCustomerOverview];
            [weakSelf.tableView reloadData];
        }] forControlEvents:UIControlEventTouchUpInside];
        [barItems addObject:btn];
    }
    UIView *sp = [UIView new];
    [sp setContentHuggingPriority:UILayoutPriorityFittingSizeLevel forAxis:UILayoutConstraintAxisHorizontal];
    [barItems addObject:sp];

    NSArray<NSString *> *sortLabels = @[@"积分 ▾", @"累计米 ▾", @"本月采 ▾", @"运费 ▾"];
    NSInteger sIdx = MIN(MAX(0, self.customerSortMode), (NSInteger)sortLabels.count - 1);
    UIButton *sortBtn = [WXMemberUI quickChipButtonWithTitle:sortLabels[(NSUInteger)sIdx] selected:(sIdx > 0)];
    if (sIdx == 0) sortBtn.backgroundColor = WXUISurface();
    [sortBtn addTarget:self action:@selector(chooseCustomerSortMode) forControlEvents:UIControlEventTouchUpInside];
    [barItems addObject:sortBtn];

    UIStackView *filterBar = WXUIStack(barItems, UILayoutConstraintAxisHorizontal, 6.0);
    filterBar.alignment = UIStackViewAlignmentCenter;

    WXUISetTableHeader(self.tableView, WXUIStack(@[card, filterBar], UILayoutConstraintAxisVertical, 10.0));
}

- (void)chooseCustomerSortMode {
    UIAlertController *sheet = [WXMemberUI alertControllerWithTitle:@"客户排序方式"
        message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    NSArray<NSString *> *names = @[@"按可用积分（从高到低）", @"按累计采购米数（从高到低）", @"按本月净采购（从高到低）", @"按运费补贴余额（从高到低）"];
    __weak typeof(self) weakSelf = self;
    for (NSUInteger i = 0; i < names.count; i++) {
        NSString *t = (self.customerSortMode == (NSInteger)i) ? [@"✓ " stringByAppendingString:names[i]] : names[i];
        [sheet addAction:[UIAlertAction actionWithTitle:t style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            weakSelf.customerSortMode = (NSInteger)i;
            [weakSelf reloadCustomers];
            [weakSelf updateCustomerOverview];
            [weakSelf.tableView reloadData];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = self.tableView;
    sheet.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(self.tableView.bounds), 120, 1, 1);
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)updateLevelOverview {
    NSArray *levels = self.cfg.levels;
    NSInteger highest = 0;
    for (NSDictionary *level in levels) highest = MAX(highest, [level[@"min"] integerValue]);
    WXUIBentoMetricView *countM = [[WXUIBentoMetricView alloc] initWithTitle:@"会员等级体系" symbol:@"crown.fill" tint:WXUIHonor()];
    WXUIBentoMetricView *highM  = [[WXUIBentoMetricView alloc] initWithTitle:@"最高门槛" symbol:@"arrow.up.right.circle.fill" tint:WXUIAccent()];
    [countM setValue:[NSString stringWithFormat:@"%lu", (unsigned long)levels.count] unit:@"档" accentColor:UIColor.labelColor];
    [highM  setValue:[NSNumberFormatter localizedStringFromNumber:@(highest) numberStyle:NSNumberFormatterDecimalStyle] ?: @"0"
                unit:@"米" accentColor:UIColor.labelColor];
    WXUIBentoGridCard *card = [[WXUIBentoGridCard alloc] initWithMetrics:@[countM, highM] title:nil];
    [card setFooterView:WXUILabel(@"按累计采购米数自动判级", UIFontTextStyleFootnote, UIColor.secondaryLabelColor)];
    WXUISetTableHeader(self.tableView, card);
}

- (NSArray<NSString *> *)customerList {
    return self.customers ?: @[];
}

- (void)reloadCustomers {
    WXPointsStore *store = [WXPointsStore sharedStore];
    NSArray<NSString *> *all = [store allWxidsSortedByPoints];
    if (self.customersOnly && !self.listMonthlyBreakdown) {
        self.listMonthlyBreakdown = [store monthlyMeterBreakdownForDate:NSDate.date] ?: @{};
    }
    NSString *query = [self.navigationItem.searchController.searchBar.text
        stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSMutableArray<NSString *> *matched = [NSMutableArray arrayWithCapacity:all.count];
    for (NSString *wxid in all) {
        if (self.customersOnly && self.customerFilterMode == 1) {
            if ([self.listMonthlyBreakdown[wxid][@"net"] integerValue] <= 0) continue;
        } else if (self.customersOnly && self.customerFilterMode == 2) {
            if ([self.listFreightBalances[wxid] integerValue] <= 0) continue;
        }
        if (self.customersOnly && query.length > 0) {
            NSString *tags = [[store tagsForWxid:wxid] componentsJoinedByString:@" "];
            NSString *phone = [store shippingForWxid:wxid][@"phone"] ?: @"";
            if (![wxid localizedCaseInsensitiveContainsString:query] &&
                ![[store aliasForWxid:wxid] localizedCaseInsensitiveContainsString:query] &&
                ![tags localizedCaseInsensitiveContainsString:query] &&
                ![phone localizedCaseInsensitiveContainsString:query]) {
                continue;
            }
        }
        [matched addObject:wxid];
    }
    if (self.customersOnly && self.customerSortMode > 0) {
        NSInteger mode = self.customerSortMode;
        NSDictionary *mb = self.listMonthlyBreakdown;
        NSDictionary *fb = self.listFreightBalances;
        [matched sortUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
            NSInteger va = 0, vb = 0;
            if (mode == 1) { va = [store metersForWxid:a]; vb = [store metersForWxid:b]; }
            else if (mode == 2) { va = [mb[a][@"net"] integerValue]; vb = [mb[b][@"net"] integerValue]; }
            else if (mode == 3) { va = [fb[a] integerValue]; vb = [fb[b] integerValue]; }
            if (va != vb) return vb > va ? NSOrderedDescending : NSOrderedAscending;
            return [a compare:b];
        }];
    }
    self.customers = matched;
    self.tableView.backgroundView.hidden = self.customers.count > 0;
    UIImageView *icon = [self.tableView.backgroundView viewWithTag:8803];
    if (icon) {
        UIImageSymbolConfiguration *sym = [UIImageSymbolConfiguration configurationWithPointSize:38 weight:UIImageSymbolWeightLight];
        icon.image = [UIImage systemImageNamed:(query.length ? @"magnifyingglass" : @"person.crop.circle.badge.plus") withConfiguration:sym];
    }
    if (query.length) {
        self.customerEmptyLabel.text = @"未找到匹配的客户";
    } else if (self.customersOnly && self.customerFilterMode == 1) {
        self.customerEmptyLabel.text = @"本月暂无净采购 > 0 的开单客户";
    } else if (self.customersOnly && self.customerFilterMode == 2) {
        self.customerEmptyLabel.text = @"当前没有可用运费补贴余额的客户";
    } else {
        self.customerEmptyLabel.text = @"暂无客户\n在微信聊天中发送 #下单100米 即可自动建档";
    }
}

- (void)updateSearchResultsForSearchController:(UISearchController *)searchController {
    [self reloadCustomers];
    [self.tableView reloadData];
}

#pragma mark - 文案块 / 板块排序入口

- (void)openBlocksEditor {
    // 分块模式没开就先开启，否则排序不生效
    if (!self.cfg.noticeUseBlocks) {
        self.cfg.noticeUseBlocks = YES;
        [self.cfg save];
    }
    // 让用户选加分还是减分场景
    UIAlertController *pick = [WXMemberUI alertControllerWithTitle:@"选择通知类型"
        message:@"分别设置加分/减分文案块，可拖动排序、开关、点行编辑文字。"
        preferredStyle:UIAlertControllerStyleAlert];
    [pick addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [pick addAction:[UIAlertAction actionWithTitle:@"减分/调整文案" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [self presentBlocksEditorForAdd:NO];
    }]];
    [pick addAction:[UIAlertAction actionWithTitle:@"加分/登记文案" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [self presentBlocksEditorForAdd:YES];
    }]];
    [self presentViewController:pick animated:YES completion:nil];
}

- (void)presentBlocksEditorForAdd:(BOOL)isAdd {
    NSArray *src = isAdd ? self.cfg.noticeBlocks : self.cfg.subNoticeBlocks;
    if (src.count == 0) src = isAdd ? kWXDefaultNoticeBlocks : kWXDefaultSubNoticeBlocks;
    NSMutableArray *copy = [NSMutableArray array];
    for (NSDictionary *b in src) [copy addObject:[b mutableCopy]];

    WXBlocksOrderVC *vc = [WXBlocksOrderVC new];
    vc.titleText = isAdd ? @"加分文案块（拖动排序）" : @"减分文案块（拖动排序）";
    vc.blocks = copy;
    vc.onSave = ^(NSArray *blocks) {
        if (isAdd) self.cfg.noticeBlocks = blocks; else self.cfg.subNoticeBlocks = blocks;
        self.cfg.noticeUseBlocks = YES;
        [self syncRankBlocks];   // 块页里 rank 块跟随「客户通知显示排名」，避免两处不一致
        [self.cfg save];
        [self.tableView reloadData];
    };
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
    nav.modalPresentationStyle = UIModalPresentationFullScreen;
    [self presentViewController:nav animated:YES completion:nil];
}

- (void)openSectionOrderEditor {
    WXSectionOrderVC *vc = [WXSectionOrderVC new];
    vc.order = [self.displayOrder mutableCopy];
    vc.onSave = ^(NSArray *order) {
        self.cfg.sectionOrder = order;
        [self.cfg save];
        // 同步显示顺序
        NSMutableArray *o = [NSMutableArray array];
        for (NSString *t in order) if ([self.sections containsObject:t] && ![o containsObject:t]) [o addObject:t];
        for (NSString *t in self.sections) if (![o containsObject:t]) [o addObject:t];
        self.displayOrder = o;
        [self.tableView reloadData];
    };
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
    nav.modalPresentationStyle = UIModalPresentationFullScreen;
    [self presentViewController:nav animated:YES completion:nil];
}

- (void)close {
    [self.cfg save];
    [[NSNotificationCenter defaultCenter] postNotificationName:kWXSettingsPanelDidClose object:nil];
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)reloadLogs {
    self.logs = [[WXPointsStore sharedStore] operationLogs];
}

#pragma mark - 板块顺序映射

/// 显示位置 -> 真实板块索引（cellForRow 等 hardcoded sec 分支用真实索引）
- (NSInteger)realSectionForDisplay:(NSInteger)display {
    if ([self.settingsTitle isEqualToString:@"占位符文案"]) return 3;
    if (display < 0 || display >= (NSInteger)self.displayOrder.count) return display;
    NSString *title = self.displayOrder[display];
    NSInteger real = [self.sections indexOfObject:title];
    return real == NSNotFound ? display : real;
}

#pragma mark - 折叠 / 排序

- (BOOL)isCollapsed:(NSInteger)displaySection {
    NSInteger real = [self realSectionForDisplay:displaySection];
    return [self.collapsed containsObject:@(real)];
}

- (void)toggleSection:(UIButton *)sender {
    NSInteger real = [self realSectionForDisplay:sender.tag];
    NSNumber *key = @(real);
    if ([self.collapsed containsObject:key]) [self.collapsed removeObject:key];
    else [self.collapsed addObject:key];
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
    UIImageView *chevron = [sender.superview viewWithTag:9201];
    BOOL isCollapsed = [self.collapsed containsObject:key];
    if (chevron) {
        [UIView animateWithDuration:0.22 animations:^{
            chevron.transform = isCollapsed ? CGAffineTransformIdentity : CGAffineTransformMakeRotation((CGFloat)M_PI_2);
        }];
    }
    [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:sender.tag]
                  withRowAnimation:UITableViewRowAnimationAutomatic];
}

- (void)toggleAllSections {
    if (self.collapsed.count == 0) {
        for (NSInteger i = 0; i < self.sections.count; i++) [self.collapsed addObject:@(i)];
        ((UIBarButtonItem *)self.navigationItem.rightBarButtonItems.firstObject).title = @"全部展开";
    } else {
        [self.collapsed removeAllObjects];
        ((UIBarButtonItem *)self.navigationItem.rightBarButtonItems.firstObject).title = @"全部收起";
    }
    [self.tableView reloadData];
}

- (void)toggleSort {
    // 之前只是 setEditing，但 canMoveRow 只允许「自定义展示」区，
    // 大多数板块不可拖动，用户点了看起来"没反应"。改成明确的排序入口菜单。
    UIAlertController *sheet = [WXMemberUI alertControllerWithTitle:@"排序"
        message:@"选择要调整顺序的内容"
        preferredStyle:UIAlertControllerStyleActionSheet];
    [sheet addAction:[UIAlertAction actionWithTitle:@"后台板块顺序（各板块上下位置）"
        style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [self openSectionOrderEditor];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"通知文案块（客户看到的文案）"
        style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [self openBlocksEditor];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"自定义内容（展示区条目）"
        style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [self.tableView setEditing:!self.tableView.editing animated:YES];
        ((UIBarButtonItem *)self.navigationItem.rightBarButtonItems.lastObject).title =
            self.tableView.editing ? @"完成" : @"排序";
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.barButtonItem =
        self.navigationItem.rightBarButtonItems.lastObject;
    [self presentViewController:sheet animated:YES completion:nil];
}

#pragma mark - 表格数据

- (NSArray<NSArray<NSNumber *> *> *)noticeTitleRows {
    return @[@[@18,@19,@24,@25,@26], @[@20,@21,@22,@23,@14,@27], @[@37,@38,@39,@40],
             @[@15,@16,@17,@42,@28,@29,@30,@31,@32,@33,@34,@35,@36]];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    if ([self.settingsTitle isEqualToString:@"占位符文案"]) return self.noticeTitleRows.count;
    return self.displayOrder.count;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if ([self.settingsTitle isEqualToString:@"占位符文案"]) return self.noticeTitleRows[section].count;
    NSInteger real = [self realSectionForDisplay:section];
    if ([self.collapsed containsObject:@(real)]) return 0;
    switch (real) {
        case 0: return self.visibleSettingsSections.count ? 1 : 2;
        case 1: return [self.settingsTitle isEqualToString:@"数据与安全"] ? 8 : 6;
        case 2: return 10;
        case 3:
            if ([self.settingsTitle isEqualToString:@"客户称呼方式"]) return 3;
            return [self.settingsTitle isEqualToString:@"客户通知"] ? 17 : 12;
        case 4: return self.cfg.customBlocks.count + 1;
        case 5: return self.cfg.levels.count + 5;   // 等级列表 + 添加 + 升级提醒模板 + 升级福利模板 + 复制配置 + 粘贴导入
        case 6: return self.visibleSettingsSections.count ? 8 : 9;
        case 7:
            if (!self.visibleSettingsSections.count) return 12 + [WXPluginBridge extensionEntries].count;
            if ([self.settingsTitle isEqualToString:@"运行诊断"]) return 2;
            if ([self.settingsTitle isEqualToString:@"开发者工具"]) return 3 + [WXPluginBridge extensionEntries].count;
            if ([self.settingsTitle isEqualToString:@"数据与安全"]) return 14;
            return 8;
        case 8: return [self customerList].count;          // 客户管理
        case 9:
            if ([self.settingsTitle isEqualToString:@"运行诊断"]) return MIN(self.logs.count, (NSUInteger)3) + 1;
            if ([self.settingsTitle isEqualToString:@"操作日志"]) {
                NSUInteger shown = MIN(self.logs.count, self.logPageLimit ?: 30);
                return shown + (shown < self.logs.count ? 1 : 0);
            }
            return MIN(self.logs.count, (NSUInteger)40);
        default: return 0;
    }
}

- (NSInteger)settingsRowForDisplay:(NSInteger)row section:(NSInteger)section {
    if (section == 0 && self.visibleSettingsSections.count) return 1;
    if (section == 2 && [self.settingsTitle isEqualToString:@"记账指令"])
        return [@[@10, @0, @1, @2, @9, @7, @8, @3, @4, @5][row] integerValue];
    if (section == 3 && [self.settingsTitle isEqualToString:@"客户称呼方式"]) return 50 + row;
    if (section == 3 && [self.settingsTitle isEqualToString:@"客户通知"])
        return [@[@0,@9,@12,@1,@3,@41,@44,@45,@47,@48,@43,@13,@4,@10,@40,@5,@2][row] integerValue];
    if (section == 6 && self.visibleSettingsSections.count) return [@[@0,@1,@7,@2,@4,@5,@6,@3][row] integerValue];
    if (section == 7 && [self.settingsTitle isEqualToString:@"数据与安全"]) return [@[@(-2),@(-6),@(-4),@(-3),@(-7),@0,@1,@2,@3,@4,@(-5),@5,@6,@7][row] integerValue];
    if (section == 7 && [self.settingsTitle isEqualToString:@"运行诊断"]) return row == 0 ? 11 : -1;
    if (section == 7 && [self.settingsTitle isEqualToString:@"开发者工具"]) return row + (row < 3 ? 8 : 9);
    return row;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if ([self.settingsTitle isEqualToString:@"占位符文案"])
        return @[@"客户信息", @"采购与积分", @"推荐奖励", @"升级与其他"][section];
    if (!self.visibleSettingsSections.count || section >= (NSInteger)self.displayOrder.count) return nil;
    NSString *title = self.displayOrder[section];
    if ([self.settingsTitle isEqualToString:@"运行诊断"] && [title isEqualToString:@"数据管理"]) return @"系统状态";
    if ([self.settingsTitle isEqualToString:@"数据与安全"]) {
        if ([title isEqualToString:@"入口与安全"]) return @"安全密码与云端接入";
        if ([title isEqualToString:@"数据管理"]) return @"双向同步、导出与备份";
    }
    if ([title isEqualToString:self.settingsTitle] || [title isEqualToString:@"数据概览"]) return nil;
    return title;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if ([self.settingsTitle isEqualToString:@"数据与安全"]) {
        NSString *secTitle = section < (NSInteger)self.displayOrder.count ? self.displayOrder[section] : @"";
        if ([secTitle isEqualToString:@"入口与安全"]) {
            return @"修改客户页网址、接口地址或密钥后，请使用下方「立即双向同步」核验连接状态。";
        }
        if ([secTitle isEqualToString:@"数据管理"]) {
            return @"「清空所有积分数据」只清本机并自动备份；「一键清理所有数据」可彻底恢复出厂，并支持验证管理员密码后同步清空云端。";
        }
    }
    if ([self.settingsTitle isEqualToString:@"记账指令"] && section == 1) {
        return @"推荐开启「发送前拦截指令」与「自动填入客户通知」：发出的 # 指令不进客户聊天，通知自动进入输入框等你确认。修改开关后，在客户聊天输入指令前缀加「通知」（默认 #通知）可重新生成最近一次拿货通知，不重复记账。";
    }
    return nil;
}

- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
    if (self.customersOnly || self.visibleSettingsSections.count) return nil;
    CGFloat w = tableView.bounds.size.width;
    UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0, 0, w, 48)];
    v.backgroundColor = [UIColor clearColor];

    UIView *card = [[UIView alloc] initWithFrame:CGRectMake(20, 4, MAX(100, w - 40), 42)];
    card.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    card.backgroundColor = WXUISurface();
    card.layer.cornerCurve = kCACornerCurveContinuous;
    card.layer.cornerRadius = 14;
    [WXMemberUI applyHairlineBorderToLayer:card.layer traitCollection:self.traitCollection];
    [v addSubview:card];

    NSString *title = (section >= 0 && section < (NSInteger)self.displayOrder.count)
        ? self.displayOrder[section] : @"";
    UILabel *label = [[UILabel alloc] initWithFrame:CGRectMake(16, 0, MAX(60, card.bounds.size.width - 52), 42)];
    label.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    label.text = title;
    label.font = WXUIFont(15.0, UIFontWeightSemibold);
    label.textColor = [UIColor labelColor];
    [card addSubview:label];

    UIImageSymbolConfiguration *sym = [UIImageSymbolConfiguration configurationWithPointSize:12 weight:UIImageSymbolWeightSemibold];
    UIImageView *chevron = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"chevron.right" withConfiguration:sym]];
    chevron.tag = 9201;
    chevron.tintColor = WXUIAccent();
    chevron.contentMode = UIViewContentModeScaleAspectFit;
    chevron.frame = CGRectMake(card.bounds.size.width - 30, 14, 14, 14);
    chevron.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    chevron.transform = [self isCollapsed:section] ? CGAffineTransformIdentity : CGAffineTransformMakeRotation((CGFloat)M_PI_2);
    [card addSubview:chevron];

    UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
    btn.frame = card.bounds;
    btn.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    btn.tag = section;
    [btn addTarget:self action:@selector(toggleSection:) forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:btn];
    return v;
}

- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section {
    if (self.visibleSettingsSections.count) return UITableViewAutomaticDimension;
    return self.customersOnly ? 12 : 48;
}

- (NSString *)joinArray:(NSArray *)arr {
    return [arr componentsJoinedByString:@"，"];
}

- (void)setDetail:(NSString *)text forCell:(UITableViewCell *)cell {
    WXUIStyleCell(cell);
    cell.detailTextLabel.text = text;
    cell.detailTextLabel.numberOfLines = 0;
    cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
}

- (void)addSwitch:(UISwitch *)sw toCell:(UITableViewCell *)cell {
    sw.onTintColor = WXSettingsBrandColor();
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.accessoryView = sw;
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    [sw addTarget:self action:@selector(switchChanged:) forControlEvents:UIControlEventValueChanged];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"cell"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle
                                      reuseIdentifier:@"cell"];
    }
    WXUIStyleCell(cell);
    cell.textLabel.text = @"";
    cell.detailTextLabel.text = @"";
    cell.imageView.image = nil;
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    cell.accessoryView = nil;
    cell.selectionStyle = UITableViewCellSelectionStyleDefault;
    cell.textLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    cell.textLabel.adjustsFontForContentSizeCategory = YES;
    cell.textLabel.textColor = [UIColor labelColor];
    cell.textLabel.numberOfLines = 1;
    cell.detailTextLabel.numberOfLines = 1;
    cell.detailTextLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
    cell.showsReorderControl = NO;
    cell.indentationLevel = 0;
    cell.indentationWidth = 10.0;
    UIView *oldBar = [cell.contentView viewWithTag:8801];
    if (oldBar) oldBar.hidden = YES;
    UIView *oldEmpty = [cell.contentView viewWithTag:8802];
    if (oldEmpty) [oldEmpty removeFromSuperview];

    NSInteger sec = [self realSectionForDisplay:indexPath.section], row = indexPath.row;
    BOOL titlePage = [self.settingsTitle isEqualToString:@"占位符文案"];
    row = titlePage ? self.noticeTitleRows[indexPath.section][row].integerValue : [self settingsRowForDisplay:row section:sec];

    if (sec == 0) {
        NSDictionary *st = [[WXPointsStore sharedStore] statistics];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        cell.accessoryType = UITableViewCellAccessoryNone;
        if (row == 0) {
            cell.textLabel.text = @"经营总览";
            cell.imageView.image = WXSettingsRowIcon(@"chart.bar.fill", WXSettingsBrandColor());
            [self setDetail:[NSString stringWithFormat:@"客户 %@ 位 · 总积分 %@ · 累计采购 %@ 米",
                             st[@"customers"], st[@"totalPoints"], st[@"totalMeters"]] forCell:cell];
        } else {
            cell.textLabel.text = @"按等级查看客户分布";
            cell.textLabel.textColor = WXSettingsBrandColor();
            cell.imageView.image = WXSettingsRowIcon(@"chart.pie.fill", WXUIWarningColor());
            NSDictionary *lv = st[@"levels"];
            NSMutableArray *parts = [NSMutableArray array];
            for (NSString *k in lv) [parts addObject:[NSString stringWithFormat:@"%@ %@人", k, lv[k]]];
            [self setDetail:(parts.count > 0 ? [parts componentsJoinedByString:@"  "] : @"暂无数据 · 点击按等级查看") forCell:cell];
            cell.selectionStyle = UITableViewCellSelectionStyleDefault;
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        }
    }
    else if (sec == 1) {
        if (row == 0) {
            cell.textLabel.text = @"后台入口";
            cell.imageView.image = WXSettingsRowIcon(@"app.badge.checkmark", WXSettingsBrandColor());
            BOOL regOK = [WXPluginRegister isRegistered];
            BOOL hasFW = [WXPluginRegister frameworkInstalled];
            NSString *status = regOK ? @"已显示在「我」→「插件」列表（会员工作台）"
                               : (hasFW ? @"插件框架已装，正在注册…请用 #设置 唤出"
                                        : @"未装插件框架，请用 #设置 唤出");
            [self setDetail:status forCell:cell];
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            cell.accessoryType = UITableViewCellAccessoryNone;
            cell.textLabel.textColor = regOK ? [UIColor labelColor] : WXUIWarningColor();
        } else if (row == 1) {
            cell.textLabel.text = @"管理密码";
            cell.imageView.image = WXSettingsRowIcon(@"lock.fill", WXUIBlueColor());
            [self setDetail:([WXAppLock shared].isPasswordSet ? @"已设置 · 点击修改（需旧密码）" : @"未设置 · 点击设置") forCell:cell];
        } else if (row == 2) {
            cell.textLabel.text = @"密码保护范围";
            cell.imageView.image = WXSettingsRowIcon(@"checkmark.shield.fill", WXUIBlueColor());
            NSUInteger n = 0;
            for (NSString *k in self.cfg.protectedActions.allKeys) {
                if ([self.cfg.protectedActions[k] boolValue]) n++;
            }
            [self setDetail:[NSString stringWithFormat:@"已开启 %lu 项操作保护", (unsigned long)n] forCell:cell];
        } else if (row == 3) {
            cell.textLabel.text = @"客户页网址（#会员）";
            cell.imageView.image = WXSettingsRowIcon(@"globe", WXUIAccent());
            [self setDetail:[WXSyncService currentMallURL] forCell:cell];
        } else if (row == 4) {
            cell.textLabel.text = @"同步接口地址";
            cell.imageView.image = WXSettingsRowIcon(@"network", WXUIBlueColor());
            [self setDetail:[WXSyncService currentSyncAPIBaseURL] forCell:cell];
        } else if (row == 5) {
            cell.textLabel.text = @"同步密钥";
            cell.imageView.image = WXSettingsRowIcon(@"key.fill", WXUIWarningColor());
            WXSyncService *sync = [WXSyncService sharedService];
            NSDictionary *rep = [sync cachedRepInfo];
            NSString *repName = [rep[@"name"] isKindOfClass:[NSString class]] ? rep[@"name"] : nil;
            NSString *keyDesc = sync.hasRepKey
                ? (repName.length ? [NSString stringWithFormat:@"已设置（%@）· 点击更换", repName] : @"已设置 · 点击更换")
                : @"未设置 · 点击设置";
            [self setDetail:keyDesc forCell:cell];
        } else if (row == 6 && [self.settingsTitle isEqualToString:@"数据与安全"]) {
            cell.textLabel.text = @"网页管理后台";
            cell.textLabel.textColor = WXSettingsBrandColor();
            cell.imageView.image = WXSettingsRowIcon(@"safari.fill", WXSettingsBrandColor());
            [self setDetail:[NSString stringWithFormat:@"点击打开或修改网址：%@", [WXSyncService currentAdminURL]] forCell:cell];
        } else if (row == 7 && [self.settingsTitle isEqualToString:@"数据与安全"]) {
            cell.textLabel.text = @"管理密码免密时长";
            cell.imageView.image = WXSettingsRowIcon(@"timer", WXUIBlueColor());
            NSInteger mins = [WXAppLock shared].sessionGraceMinutes;
            NSString *graceDesc = mins <= 0
                ? @"每次验证（最严格）· 退后台自动锁定"
                : [NSString stringWithFormat:@"%ld 分钟内免重复输密 · 高危操作仍强制验证", (long)mins];
            [self setDetail:graceDesc forCell:cell];
        } else {
            cell.textLabel.text = @"板块排序";
            cell.imageView.image = WXSettingsRowIcon(@"arrow.up.arrow.down", WXSettingsBrandColor());
            [self setDetail:@"调整后台各板块的上下顺序" forCell:cell];
            cell.textLabel.textColor = WXSettingsBrandColor();
        }
    }
    else if (sec == 2) {
        if (row == 10) {
            cell.textLabel.text = @"常用指令速查";
            cell.textLabel.textColor = WXSettingsBrandColor();
            cell.imageView.image = WXSettingsRowIcon(@"book.fill", WXSettingsBrandColor());
            [self setDetail:[NSString stringWithFormat:@"%@下单100米 / %@退货50米 / %@兑换200 / %@推荐1 / %@会员",
                             self.cfg.prefix, self.cfg.prefix, self.cfg.prefix, self.cfg.prefix, self.cfg.prefix] forCell:cell];
            return cell;
        }
        NSArray *titles = @[@"指令前缀", @"下单指令", @"积分指令", @"查询指令", @"全部客户速览指令", @"设置面板指令", @"快捷备注标签", @"兑换指令", @"退货指令", @"推荐伙伴奖励积分"];
        NSArray *icons = @[@"number", @"bag.badge.plus", @"plus.circle", @"magnifyingglass", @"list.bullet.rectangle", @"gearshape", @"tag", @"gift", @"arrow.uturn.backward", @"person.2.fill"];
        cell.textLabel.text = titles[row];
        cell.imageView.image = WXSettingsRowIcon(icons[row], row == 9 ? WXUIWarningColor() : WXSettingsBrandColor());
        switch (row) {
            case 0: [self setDetail:self.cfg.prefix forCell:cell]; break;
            case 1: [self setDetail:[NSString stringWithFormat:@"%@下单100米 · 加 100 米和 100 积分", self.cfg.prefix] forCell:cell]; break;
            case 2: [self setDetail:[NSString stringWithFormat:@"%@积分100 · 加 100 积分", self.cfg.prefix] forCell:cell]; break;
            case 9:
                [self setDetail:[NSString stringWithFormat:@"每人奖励 %ld 积分（点击修改 · 指令 %@推荐1）", (long)self.cfg.referralPointsPerPerson, self.cfg.prefix] forCell:cell];
                cell.textLabel.textColor = WXUIBlueColor();
                break;
            case 3: [self setDetail:[self joinArray:self.cfg.queryCommands] forCell:cell]; break;
            case 4: [self setDetail:[self joinArray:self.cfg.exportCommands] forCell:cell]; break;
            case 5: [self setDetail:self.cfg.settingsCommand forCell:cell]; break;
            case 6: [self setDetail:[self joinArray:self.cfg.quickNotes] forCell:cell]; break;
            case 7: [self setDetail:[NSString stringWithFormat:@"%@兑换10 · 扣 10 积分，记录 1 次兑换", self.cfg.prefix] forCell:cell]; break;
            case 8: [self setDetail:[NSString stringWithFormat:@"%@退货100 · 扣减 100 米和对应积分", self.cfg.prefix] forCell:cell]; break;
        }
        if (row == 1 || row == 2 || row == 7 || row == 8) {
            cell.accessoryType = UITableViewCellAccessoryNone;
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
        }
    }
    else if (sec == 3) {
        if (titlePage && row == 42) {
            cell.textLabel.text = @"最高等级提示";
            cell.imageView.image = WXSettingsRowIcon(@"crown.fill", WXUIWarningColor());
            [self setDetail:self.cfg.topTierNotice.length ? self.cfg.topTierNotice : @"已达最高等级时显示" forCell:cell];
        } else if (!titlePage && row == 41) {
            cell.textLabel.text = @"显示伙伴推荐";
            cell.imageView.image = WXSettingsRowIcon(@"person.2.fill", WXSettingsBrandColor());
            [self setDetail:self.cfg.showReferralCountInNotice ? @"已开启 · 显示「伙伴推荐：X 人 [握手]」" : @"已关闭 · 通知中隐藏伙伴推荐行" forCell:cell];
            UISwitch *sw = [UISwitch new]; sw.on = self.cfg.showReferralCountInNotice; sw.tag = 310;
            [self addSwitch:sw toCell:cell];
        } else if (!titlePage && (row == 44 || row == 45)) {
            BOOL balance = row == 44;
            cell.textLabel.text = balance ? @"通知显示运费余额" : @"通知显示运费有效期";
            cell.imageView.image = WXSettingsRowIcon(balance ? @"truck.box" : @"calendar", WXUIAccent());
            [self setDetail:balance ? @"仅用于客户采购通知" : @"有多笔补贴时显示最近到期的日期及金额" forCell:cell];
            UISwitch *control = [UISwitch new];
            control.tag = balance ? 312 : 313;
            control.on = balance ? self.cfg.showFreightBalanceInNotice : self.cfg.showFreightExpiryInNotice;
            [self addSwitch:control toCell:cell];
        } else if (!titlePage && row == 47) {
            cell.textLabel.text = @"附带会员礼遇入口（专属短链）";
            cell.imageView.image = WXSettingsRowIcon(@"link.circle.fill", WXSettingsBrandColor());
            [self setDetail:self.cfg.showMemberLinkInNotice
                ? @"已开启 · 通知附带「会员商城：专属短链」（无短链自动跳过）"
                : @"已关闭 · 通知不附带会员商城短链" forCell:cell];
            UISwitch *sw = [UISwitch new]; sw.on = self.cfg.showMemberLinkInNotice; sw.tag = 314;
            [self addSwitch:sw toCell:cell];
        } else if (!titlePage && row == 48) {
            cell.textLabel.text = @"编辑会员专属链接文案";
            cell.imageView.image = WXSettingsRowIcon(@"square.and.pencil", WXUIBlueColor());
            NSString *firstLine = [[self.cfg.memberLinkTemplate ?: kWXDefaultMemberLinkTemplate componentsSeparatedByString:@"\n"] firstObject] ?: @"";
            [self setDetail:firstLine.length ? firstLine : @"自定义 #会员 / 发专链 统一发送文案" forCell:cell];
        } else if (!titlePage && row == 43) {
            cell.textLabel.text = @"下单后弹出粘贴地址横幅";
            cell.imageView.image = WXSettingsRowIcon(@"shippingbox.fill", WXUIAccent());
            [self setDetail:self.cfg.alwaysShowShippingBanner ? @"已开启 · 新老客下单均提示核对/粘贴新地址" : @"仅无地址新客弹出" forCell:cell];
            UISwitch *sw = [UISwitch new]; sw.on = self.cfg.alwaysShowShippingBanner; sw.tag = 311;
            [self addSwitch:sw toCell:cell];
        } else if (!titlePage && row == 40) {
            cell.textLabel.text = @"客户查询回复";
            cell.imageView.image = WXSettingsRowIcon(@"bubble.left", WXUINeutralColor());
            [self setDetail:@"自动发送已暂停。收到查询后，可复制结果手动回复。" forCell:cell];
            cell.accessoryType = UITableViewCellAccessoryNone;
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
        } else if (row >= 50) {
            NSUInteger index = row - 50;
            NSArray *labels = @[@"识别客户微信名", @"识别备注名", @"识别性别"];
            NSArray *details = @[@"使用客户在微信里设置的昵称", @"与微信名都勾选时优先使用备注",
                @"男称老板，女称老板娘，资料没有性别时只用已识别的名字"];
            NSArray *options = @[@(WXNoticeSalutationNickname), @(WXNoticeSalutationRemark), @(WXNoticeSalutationGender)];
            NSArray *icons = @[@"person.crop.circle", @"pencil.and.outline", @"figure.stand"];
            cell.textLabel.text = labels[index];
            cell.imageView.image = WXSettingsRowIcon(icons[index], WXSettingsBrandColor());
            [self setDetail:details[index] forCell:cell];
            cell.accessoryType = (self.cfg.salutationOptions & [options[index] unsignedIntegerValue])
                ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
        } else if (row >= 18) {
            NSString *token = [WXSettings noticeFieldTitleTokens][row - 18];
            cell.textLabel.text = [NSString stringWithFormat:@"%@ 标题", token];
            cell.imageView.image = WXSettingsRowIcon(@"textformat", WXUIBlueColor());
            [self setDetail:self.cfg.noticeFieldTitles[token] ?: @"跟随模板排版" forCell:cell];
        } else if (row >= 13) {
            NSArray *labels = @[@"占位符文案", @"积分排名标题", @"升级提醒文案", @"升级福利文案", @"自定义展示内容"];
            NSArray *icons = @[@"curlybraces", @"trophy", @"arrow.up.circle", @"gift", @"square.text.square"];
            NSArray *details = @[@"排名、升级提醒、升级福利和自定义展示",
                [NSString stringWithFormat:@"{排名行} · %@：第 1 名", self.cfg.noticeRankTitle ?: kWXDefaultNoticeRankTitle],
                @"{升级提醒} · 设置升级条件的提示文字", @"{升级福利} · 设置下一等级福利的提示文字",
                @"{自定义内容} · 设置要插入的正文"];
            cell.textLabel.text = labels[row - 13];
            cell.imageView.image = WXSettingsRowIcon(icons[row - 13], WXUIBlueColor());
            [self setDetail:details[row - 13] forCell:cell];
            cell.detailTextLabel.numberOfLines = 0;
        } else if (row == 12) {
            cell.textLabel.text = @"按业务编辑通知";
            cell.imageView.image = WXSettingsRowIcon(@"doc.text", WXUIBlueColor());
            [self setDetail:@"积分、推荐、兑换和退货" forCell:cell];
        } else if (row == 0) {
            cell.textLabel.text = @"自动填入客户通知";
            cell.imageView.image = WXSettingsRowIcon(@"text.bubble.fill", WXSettingsBrandColor());
            [self setDetail:@"记账后填进输入框，你确认再发" forCell:cell];
            UISwitch *sw = [[UISwitch alloc] init]; sw.on = self.cfg.autoFillNotice; sw.tag = 300;
            [self addSwitch:sw toCell:cell];
        } else if (row == 1) {
            cell.textLabel.text = @"客户称呼方式";
            cell.imageView.image = WXSettingsRowIcon(@"person.text.rectangle", WXUIAccent());
            NSMutableArray *names = [NSMutableArray array];
            if (self.cfg.salutationOptions & WXNoticeSalutationNickname) [names addObject:@"微信名"];
            if (self.cfg.salutationOptions & WXNoticeSalutationRemark) [names addObject:@"备注名"];
            if (self.cfg.salutationOptions & WXNoticeSalutationGender) [names addObject:@"性别"];
            [self setDetail:[names componentsJoinedByString:@"＋"] forCell:cell];
        } else if (row == 2) {
            cell.textLabel.text = @"识别失败回退称呼";
            cell.imageView.image = WXSettingsRowIcon(@"person.fill.questionmark", WXUINeutralColor());
            [self setDetail:self.cfg.salutationFallback forCell:cell];
        } else if (row == 3) {
            cell.textLabel.text = @"显示当前排名";
            cell.imageView.image = WXSettingsRowIcon(@"trophy.fill", WXUIWarningColor());
            [self setDetail:self.cfg.showRankInNotice ? @"已开启 · 显示「目前排名：第 X 名[强]」" : @"已关闭 · 通知中隐藏排名行" forCell:cell];
            UISwitch *sw = [[UISwitch alloc] init]; sw.on = self.cfg.showRankInNotice; sw.tag = 301;
            [self addSwitch:sw toCell:cell];
        } else if (row == 4) {
            cell.textLabel.text = @"显示升级提醒";
            cell.imageView.image = WXSettingsRowIcon(@"arrow.up.right.circle.fill", WXSettingsBrandColor());
            [self setDetail:@"再采购多少米升级 + 升级福利" forCell:cell];
            UISwitch *sw = [[UISwitch alloc] init]; sw.on = self.cfg.showUpgradeReminder; sw.tag = 302;
            [self addSwitch:sw toCell:cell];
        } else if (row == 5) {
            cell.textLabel.text = @"自动清空指令输入";
            cell.imageView.image = WXSettingsRowIcon(@"delete.left", WXUIBlueColor());
            [self setDetail:@"防止记账指令误发给客户" forCell:cell];
            UISwitch *sw = [[UISwitch alloc] init]; sw.on = self.cfg.clearCommandInput; sw.tag = 303;
            [self addSwitch:sw toCell:cell];
        } else if (row == 6) {
            cell.textLabel.text = @"加分 / 登记通知模板";
            cell.imageView.image = WXSettingsRowIcon(@"doc.plaintext", WXSettingsBrandColor());
            [self setDetail:[self templateDetailForText:self.cfg.noticeTemplate] forCell:cell];
            cell.detailTextLabel.numberOfLines = 2;
        } else if (row == 7) {
            cell.textLabel.text = @"减分 / 调整通知模板";
            cell.imageView.image = WXSettingsRowIcon(@"doc.plaintext", WXUIWarningColor());
            [self setDetail:[self templateDetailForText:self.cfg.subNoticeTemplate] forCell:cell];
            cell.detailTextLabel.numberOfLines = 2;
        } else if (row == 8) {
            cell.textLabel.text = @"文案块排序与开关";
            cell.imageView.image = WXSettingsRowIcon(@"arrow.up.arrow.down", WXUIBlueColor());
            [self setDetail:self.cfg.noticeUseBlocks
                ? @"分块模式：可拖动排序、开关每一块"
                : @"当前为整段模板模式，点此开启分块" forCell:cell];
            cell.textLabel.textColor = WXUIBlueColor();
        } else if (row == 9) {
            cell.textLabel.text = @"预览通知效果";
            cell.imageView.image = WXSettingsRowIcon(@"eye.fill", WXSettingsBrandColor());
            [self setDetail:@"查看当前采购通知，也可对比推荐模板" forCell:cell];
            cell.textLabel.textColor = WXSettingsBrandColor();
        } else if (row == 10) {
            cell.textLabel.text = @"通知模板库";
            cell.imageView.image = WXSettingsRowIcon(@"books.vertical.fill", WXUIBlueColor());
            [self setDetail:self.cfg.memberNoticeTemplates[WXMemberPurchaseKind].length
                ? @"当前使用自定义拿货文案 · 可选用预设"
                : @"选择预设并应用到拿货通知" forCell:cell];
            cell.detailTextLabel.numberOfLines = 2;
            cell.textLabel.textColor = WXUIBlueColor();
        } else {
            cell.textLabel.text = @"文案块之间空一行";
            [self setDetail:self.cfg.blockSpacing ? @"已开启（块间空一行）" : @"已关闭（紧凑，和设置一致）" forCell:cell];
            UISwitch *sw = [[UISwitch alloc] init]; sw.on = self.cfg.blockSpacing; sw.tag = 309;
            [self addSwitch:sw toCell:cell];
        }
    }
    else if (sec == 4) {
        if (row == self.cfg.customBlocks.count) {
            cell.textLabel.text = @"＋ 添加自定义内容";
            cell.textLabel.textColor = WXUIBlueColor();
            [self setDetail:@"标题 / 文字 / 链接，可调整顺序" forCell:cell];
        } else {
            NSDictionary *b = self.cfg.customBlocks[row];
            cell.textLabel.text = [b[@"title"] length] > 0 ? b[@"title"] : @"（无标题）";
            [self setDetail:b[@"content"] forCell:cell];
            cell.detailTextLabel.numberOfLines = 2;
            UISwitch *sw = [[UISwitch alloc] init]; sw.on = [b[@"enabled"] boolValue]; sw.tag = 400 + row;
            [sw addTarget:self action:@selector(switchChanged:) forControlEvents:UIControlEventValueChanged];
            cell.accessoryType = UITableViewCellAccessoryNone;
            cell.accessoryView = sw;
            cell.selectionStyle = UITableViewCellSelectionStyleDefault;
            cell.showsReorderControl = YES;
        }
    }
    else if (sec == 5) {
        if (row == self.cfg.levels.count) {
            cell.textLabel.text = @"＋ 添加新等级";
            cell.textLabel.textColor = WXSettingsBrandColor();
            cell.imageView.image = WXSettingsRowIcon(@"plus.circle.fill", WXSettingsBrandColor());
        } else if (row == self.cfg.levels.count + 1) {
            cell.textLabel.text = @"升级提醒文案";
            cell.imageView.image = WXSettingsRowIcon(@"bell.badge", WXUIBlueColor());
            [self setDetail:self.cfg.upgradeReminderTemplate forCell:cell];
            cell.textLabel.textColor = WXUIBlueColor();
        } else if (row == self.cfg.levels.count + 2) {
            cell.textLabel.text = @"升级福利文案";
            cell.imageView.image = WXSettingsRowIcon(@"gift.fill", WXUIWarningColor());
            [self setDetail:self.cfg.upgradeBenefitTemplate forCell:cell];
            cell.textLabel.textColor = WXUIBlueColor();
        } else if (row == self.cfg.levels.count + 3) {
            cell.textLabel.text = @"复制等级配置";
            cell.textLabel.textColor = WXSettingsBrandColor();
            cell.imageView.image = WXSettingsRowIcon(@"doc.on.doc", WXSettingsBrandColor());
            [self setDetail:[NSString stringWithFormat:@"导出当前 %lu 档等级与升级文案，方便同步到其他手机", (unsigned long)self.cfg.levels.count] forCell:cell];
        } else if (row == self.cfg.levels.count + 4) {
            cell.textLabel.text = @"粘贴导入等级配置";
            cell.textLabel.textColor = WXUIBlueColor();
            cell.imageView.image = WXSettingsRowIcon(@"doc.on.clipboard", WXUIBlueColor());
            [self setDetail:@"读取剪贴板中的等级配置口令并覆盖本机" forCell:cell];
        } else {
            NSDictionary *lv = self.cfg.levels[row];
            cell.textLabel.text = lv[@"name"];
            cell.imageView.image = WXSettingsRowIcon(row == 0 ? @"crown" : @"rosette", WXUIHonor());
            NSString *benefit = lv[@"benefit"];
            NSString *threshold = [NSString stringWithFormat:@"累计采购 ≥ %@ 米", lv[@"min"]];
            [self setDetail:benefit.length ? [NSString stringWithFormat:@"%@\n%@", threshold, benefit] : threshold forCell:cell];
        }
    }
    else if (sec == 6) {
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        cell.accessoryType = UITableViewCellAccessoryNone;
        if (row == 0) {
            cell.textLabel.text = @"发送前拦截指令（推荐开）";
            cell.imageView.image = WXSettingsRowIcon(@"hand.raised.fill", WXSettingsBrandColor());
            [self setDetail:@"客户收不到 # 原始指令（不依赖发送 hook，重复指令也拦）" forCell:cell];
            UISwitch *sw = [[UISwitch alloc] init]; sw.on = self.cfg.interceptBeforeSend; sw.tag = 307;
            [self addSwitch:sw toCell:cell];
        } else if (row == 1) {
            cell.textLabel.text = @"本地吞掉指令消息";
            cell.imageView.image = WXSettingsRowIcon(@"eye.slash", WXUINeutralColor());
            [self setDetail:@"旧行为兜底：本地会话里也不显示原始指令" forCell:cell];
            UISwitch *sw = [[UISwitch alloc] init]; sw.on = self.cfg.swallowCommand; sw.tag = 0;
            [self addSwitch:sw toCell:cell];
        } else if (row == 2) {
            cell.textLabel.text = @"记账后弹出回执";
            cell.imageView.image = WXSettingsRowIcon(@"checkmark.message.fill", WXUIBlueColor());
            [self setDetail:@"只有你看得到" forCell:cell];
            UISwitch *sw = [[UISwitch alloc] init]; sw.on = self.cfg.showReceipt; sw.tag = 1;
            [self addSwitch:sw toCell:cell];
        } else if (row == 3) {
            cell.textLabel.text = @"写入 CSV 流水";
            cell.imageView.image = WXSettingsRowIcon(@"tablecells", WXUIAccent());
            [self setDetail:@"方便导出对账" forCell:cell];
            UISwitch *sw = [[UISwitch alloc] init]; sw.on = self.cfg.writeCSV; sw.tag = 2;
            [self addSwitch:sw toCell:cell];
        } else if (row == 4) {
            cell.textLabel.text = @"重复操作二次确认";
            cell.imageView.image = WXSettingsRowIcon(@"exclamationmark.shield", WXUIWarningColor());
            [self setDetail:@"短时间同客户同金额提醒" forCell:cell];
            UISwitch *sw = [[UISwitch alloc] init]; sw.on = self.cfg.duplicateConfirm; sw.tag = 304;
            [self addSwitch:sw toCell:cell];
        } else if (row == 5) {
            cell.textLabel.text = @"测试模式";
            cell.imageView.image = WXSettingsRowIcon(@"testtube.2", WXUIHonor());
            [self setDetail:@"只预览通知，不写入数据" forCell:cell];
            UISwitch *sw = [[UISwitch alloc] init]; sw.on = self.cfg.testMode; sw.tag = 305;
            [self addSwitch:sw toCell:cell];
        } else if (row == 6) {
            cell.textLabel.text = @"重复确认时间窗";
            cell.imageView.image = WXSettingsRowIcon(@"timer", WXUIBlueColor());
            cell.selectionStyle = UITableViewCellSelectionStyleDefault;
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            [self setDetail:[NSString stringWithFormat:@"%ld 秒内", (long)self.cfg.duplicateWindowSeconds] forCell:cell];
        } else if (row == 7) {
            cell.textLabel.text = @"带单位的指令输入即处理";
            cell.imageView.image = WXSettingsRowIcon(@"bolt.fill", WXUIWarningColor());
            [self setDetail:@"开启后关闭设置页即生效，默认在点击发送时识别记账指令。" forCell:cell];
            UISwitch *sw = [[UISwitch alloc] init]; sw.on = self.cfg.inputReactive; sw.tag = 308;
            [self addSwitch:sw toCell:cell];
        } else {
            cell.textLabel.text = @"客户查询回复";
            [self setDetail:@"可将查询结果复制后手动回复。" forCell:cell];
            cell.accessoryType = UITableViewCellAccessoryNone;
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
        }
    }
    else if (sec == 7) {
        if (row == -7) {
            cell.textLabel.text = @"全量打包备份与迁移";
            cell.textLabel.textColor = WXUIAccent();
            cell.imageView.image = WXSettingsRowIcon(@"archivebox.fill", WXUIAccent());
            [self setDetail:@"一键导出或导入 .wxbackup（含账本、运费、复购与配置）" forCell:cell];
            return cell;
        }
        if (row == -6) {
            cell.textLabel.text = @"全量重推本机全部账本";
            cell.textLabel.textColor = WXUIBlueColor();
            cell.imageView.image = WXSettingsRowIcon(@"icloud.and.arrow.up.fill", WXUIBlueColor());
            [self setDetail:@"把本机全部客户的订单与资料批量重推至云端（后端自动去重）" forCell:cell];
            return cell;
        }
        if (row == -5) {
            cell.textLabel.text = @"恢复出厂设置";
            cell.textLabel.textColor = WXUIDangerColor();
            cell.imageView.image = WXSettingsRowIcon(@"exclamationmark.triangle.fill", WXUIDangerColor());
            [self setDetail:@"抹掉本机全部数据/备份/复购/设置，可选输管理员密码同步清云端" forCell:cell];
            return cell;
        }
        if (row == -4) {
            cell.textLabel.text = @"自动同步与全量校对";
            cell.imageView.image = WXSettingsRowIcon(@"clock.arrow.2.circlepath", WXUIBlueColor());
            NSString *sMin = self.cfg.autoSyncIntervalMinutes <= 0 ? @"已关闭" : [NSString stringWithFormat:@"每%ld分", (long)self.cfg.autoSyncIntervalMinutes];
            NSInteger h = self.cfg.autoResyncIntervalHours;
            NSString *sHr = h <= 0 ? @"已关闭" : (h >= 24 && h % 24 == 0 ? [NSString stringWithFormat:@"每%ld天", (long)(h / 24)] : [NSString stringWithFormat:@"每%ld时", (long)h]);
            [self setDetail:[NSString stringWithFormat:@"自动双向同步：%@ · 定时全量校对：%@", sMin, sHr] forCell:cell];
            return cell;
        }
        if (row == -1) {
            cell.textLabel.text = @"开发者工具";
            cell.imageView.image = WXSettingsRowIcon(@"wrench.and.screwdriver", WXUIBlueColor());
            [self setDetail:@"对接快照和扩展接口" forCell:cell];
            return cell;
        }
        if (row == -2) {
            cell.textLabel.text = @"立即双向同步";
            cell.textLabel.textColor = WXSettingsBrandColor();
            cell.imageView.image = WXSettingsRowIcon(@"arrow.triangle.2.circlepath", WXSettingsBrandColor());
            WXSyncService *sync = [WXSyncService sharedService];
            NSDate *lastPull = [sync lastPullAt];
            NSString *pullDesc = @"尚未拉取";
            if ([lastPull isKindOfClass:[NSDate class]]) {
                NSDateFormatter *df = [NSDateFormatter new];
                df.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
                df.timeZone = [NSTimeZone timeZoneWithName:@"Asia/Shanghai"];
                df.dateFormat = @"MM-dd HH:mm";
                pullDesc = [NSString stringWithFormat:@"上次拉取 %@", [df stringFromDate:lastPull]];
            }
            [self setDetail:[NSString stringWithFormat:@"上传本地待传并拉取商城兑换/奖励（%@）", pullDesc] forCell:cell];
            return cell;
        }
        if (row == -3) {
            cell.textLabel.text = @"重置云端拉取游标";
            cell.imageView.image = WXSettingsRowIcon(@"arrow.counterclockwise.icloud", WXUIWarningColor());
            [self setDetail:@"从头重新校对云端兑换与奖励事件（按记录 ID 自动去重，不重复扣分）" forCell:cell];
            return cell;
        }
        NSArray *titles = @[@"导出积分表（CSV）", @"导出完整报告（文本）", @"复制数据目录路径",
                            @"备份管理（恢复/删除）", @"清空所有积分数据", @"恢复默认设置",
                            @"恢复默认通知模板", @"清除操作日志",
                            @"导出对接快照（JSON）", @"已接入的扩展插件", @"对接说明（给开发者）",
                            @"运行诊断（hook 状态）"];
        NSArray *icons = @[@"tablecells", @"doc.text", @"folder", @"externaldrive", @"trash.fill",
                           @"arrow.counterclockwise", @"text.badge.checkmark", @"xmark.bin",
                           @"square.and.arrow.up", @"puzzlepiece.extension", @"chevron.left.forwardslash.chevron.right",
                           @"waveform.path.ecg"];
        NSArray *details = @[@"含客户名称/识别码/标签，可存网盘", @"含所有客户明细和流水", @"去文件 App 里定位",
                             @"仅恢复本机账本，不含设置和跟进", @"会先自动备份，再清空", @"只清设置，不动积分",
                             @"通知文案改回内置默认（含文案块）", @"清空所有操作记录",
                             @"生成共享数据文件，供复购/运营插件读取",
                             [WXPluginBridge extensionSummary],
                             @"类名 / 方法 / 通知名 / 目录路径",
                             @"看收消息/发送 hook 与拦截是否生效"];
        NSArray *entries = [WXPluginBridge extensionEntries];
        if (row < 12) {
            cell.textLabel.text = titles[row];
            UIColor *icColor = (row == 4 || row == 7) ? WXUIDangerColor() : (row == 11 ? WXUIWarningColor() : WXSettingsBrandColor());
            cell.imageView.image = WXSettingsRowIcon(icons[row], icColor);
            if (row == 4 || row == 7) cell.textLabel.textColor = WXUIDangerColor();
            [self setDetail:details[row] forCell:cell];
        } else {
            NSUInteger idx = (NSUInteger)row - 12;
            if (idx < entries.count) {
                NSDictionary *e = entries[idx];
                cell.textLabel.text = e[@"title"] ?: @"扩展插件";
                [self setDetail:e[@"detail"] ?: @"" forCell:cell];
                cell.textLabel.textColor = WXUIBlueColor();
            }
        }
    }
    else if (sec == 8) {
        WXCustomerRowCell *cCell = [tableView dequeueReusableCellWithIdentifier:@"CustomerRowCell"];
        if (!cCell) {
            cCell = [[WXCustomerRowCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"CustomerRowCell"];
        }
        cCell.backgroundColor = WXUISurface();
        NSString *wxid = [self customerList][row];
        WXPointsStore *store = [WXPointsStore sharedStore];
        NSString *name = [store aliasForWxid:wxid];
        NSArray *tags = [store tagsForWxid:wxid];
        NSInteger meters = [store metersForWxid:wxid];
        NSInteger points = [store pointsForWxid:wxid];
        NSString *levelName = [self.cfg levelForMeters:meters][@"name"] ?: @"普通会员";
        NSString *tagText = tags.count > 0 ? [tags componentsJoinedByString:@" / "] : @"无标签";
        NSString *freight = self.listFreightBalances
            ? [NSString stringWithFormat:@"%@ 元", [WXFreightStore amountFromCents:[self.listFreightBalances[wxid] integerValue]]]
            : @"暂不可读";
        [cCell configureName:name level:levelName detail:tagText tierColor:WXTierColorForLevelName(levelName)
                      meters:meters points:points freight:freight];
        if (self.customersOnly) {
            cCell.manageButton.accessibilityLabel = [NSString stringWithFormat:@"管理%@", name];
            cCell.manageButton.tag = row;
            [cCell.manageButton sizeToFit];
            CGRect mf = cCell.manageButton.frame;
            mf.size.width = MAX(48.0, ceil(mf.size.width) + 8.0);
            mf.size.height = MAX(44.0, ceil(mf.size.height));
            cCell.manageButton.frame = mf;
            [cCell.manageButton removeTarget:nil action:NULL forControlEvents:UIControlEventAllEvents];
            [cCell.manageButton addTarget:self action:@selector(manageCustomer:) forControlEvents:UIControlEventTouchUpInside];
            cCell.accessoryType = UITableViewCellAccessoryNone;
            cCell.accessoryView = cCell.manageButton;
        } else {
            cCell.accessoryView = nil;
            cCell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        }
        return cCell;
    }
    else if (sec == 9) {
        BOOL preview = [self.settingsTitle isEqualToString:@"运行诊断"];
        BOOL all = [self.settingsTitle isEqualToString:@"操作日志"];
        if ((preview && row == MIN(self.logs.count, (NSUInteger)3)) ||
            (all && row == MIN(self.logs.count, self.logPageLimit ?: 30))) {
            cell.textLabel.text = preview ? @"查看全部日志" : @"加载更多";
            [self setDetail:[NSString stringWithFormat:@"已保留 %lu 条记录", (unsigned long)self.logs.count] forCell:cell];
            return cell;
        }
        if (row < self.logs.count) {
            NSDictionary *log = self.logs[row];
            cell.textLabel.text = [NSString stringWithFormat:@"%@  %@", log[@"date"] ?: @"", log[@"action"] ?: @""];
            cell.textLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
            cell.textLabel.numberOfLines = 2;
            [self setDetail:log[@"detail"] forCell:cell];
            cell.detailTextLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
            cell.detailTextLabel.numberOfLines = 2;
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        }
    }
    return cell;
}

#pragma mark - 排序 / 删除

- (BOOL)tableView:(UITableView *)tableView canMoveRowAtIndexPath:(NSIndexPath *)indexPath {
    NSInteger real = [self realSectionForDisplay:indexPath.section];
    return real == 4 && indexPath.row < self.cfg.customBlocks.count;
}

- (void)tableView:(UITableView *)tableView moveRowAtIndexPath:(NSIndexPath *)fromIndexPath toIndexPath:(NSIndexPath *)toIndexPath {
    NSInteger realFrom = [self realSectionForDisplay:fromIndexPath.section];
    NSInteger realTo = [self realSectionForDisplay:toIndexPath.section];
    if (realFrom != 4 || realTo != 4) return;
    NSMutableArray *arr = [self.cfg.customBlocks mutableCopy];
    if (fromIndexPath.row >= arr.count || toIndexPath.row >= arr.count) return;
    NSDictionary *item = arr[fromIndexPath.row];
    [arr removeObjectAtIndex:fromIndexPath.row];
    [arr insertObject:item atIndex:toIndexPath.row];
    self.cfg.customBlocks = arr;
    [self.cfg save];
}

- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath {
    NSInteger real = [self realSectionForDisplay:indexPath.section];
    return real == 4 && indexPath.row < self.cfg.customBlocks.count;
}

- (UITableViewCellEditingStyle)tableView:(UITableView *)tableView editingStyleForRowAtIndexPath:(NSIndexPath *)indexPath {
    return UITableViewCellEditingStyleDelete;
}

- (void)tableView:(UITableView *)tableView commitEditingStyle:(UITableViewCellEditingStyle)editingStyle
forRowAtIndexPath:(NSIndexPath *)indexPath {
    NSInteger real = [self realSectionForDisplay:indexPath.section];
    if (editingStyle != UITableViewCellEditingStyleDelete || real != 4) return;
    if (indexPath.row >= self.cfg.customBlocks.count) return;
    NSMutableArray *arr = [self.cfg.customBlocks mutableCopy];
    [arr removeObjectAtIndex:indexPath.row];
    self.cfg.customBlocks = arr;
    [self.cfg save];
    [tableView deleteRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationFade];
}

#pragma mark - 交互

/// v0.14.0：直接展示启动时的 hook 现场，不用翻操作日志也能确认开关是否真的生效。
- (void)showRuntimeDiag {
    NSString *d = [[NSUserDefaults standardUserDefaults] stringForKey:@"WXP_RuntimeDiag"];
    [self simpleAlert:d.length > 0 ? d : @"诊断信息尚未生成，请彻底重启微信后等 5 秒再看。"];
}

/// v0.14.0：整段模板在分块模式下不参与渲染，直接标出来，避免"编辑了却看不到效果"。
- (NSString *)templateDetailForText:(NSString *)tpl {
    NSString *flat = [tpl stringByReplacingOccurrencesOfString:@"\n" withString:@" "] ?: @"";
    if (self.cfg.noticeUseBlocks) {
        return [@"[分块模式下不生效 · 点击编辑将切换] " stringByAppendingString:flat];
    }
    return flat;
}

/// v0.14.0：生成共享快照给复购/运营插件读
- (void)exportSnapshot {
    [self requirePasswordForAction:@"export" then:^{
        NSString *path = [WXPluginBridge exportSnapshotJSON];
        if (!path) { [self simpleAlert:@"快照生成失败"]; return; }
        [self shareFileAtPath:path];
        [self reloadLogs];
    }];
}

- (void)showExtensions {
    NSArray *regs = [WXPluginBridge registeredExtensions];
    NSMutableString *s = [NSMutableString string];
    if (regs.count == 0) {
        [s appendString:@"还没有扩展插件登记。\n\n"];
    } else {
        for (NSDictionary *r in regs) {
            [s appendFormat:@"%@ · %@（%@）\n",
             r[@"title"] ?: @"扩展插件", r[@"version"] ?: @"—", r[@"source"] ?: @""];
        }
        [s appendString:@"\n"];
    }
    [s appendFormat:@"登记目录：%@", [WXPluginBridge extensionsDirectory]];
    [self simpleAlert:s];
}

- (void)showBridgeTips {
    NSString *tip = [NSString stringWithFormat:
        @"复购跟进和商城榜单共用本地会员账本。账本保存成功后，复购会自动刷新。\n\n"
        @"当前状态：%@\n\n"
        @"外部工具对接\n"
        @"账本更新通知：%@（path / time / customerCount / schema）\n"
        @"指令事件：%@（content/wxid/time）\n"
        @"只读快照：[WXPluginBridge sharedSnapshot]\n"
        @"快照文件：%@\n"
        @"插件登记目录：%@",
        [WXPluginBridge bridgeStatus],
        WeChatPointsDataFileDidUpdateNotification,
        WeChatPointsDidHandleCommandNotification,
        [WXPluginBridge snapshotPath],
        [WXPluginBridge extensionsDirectory]];
    [self simpleAlert:tip];
}

/// v0.13.5：rank 块是否显示，统一由「客户通知显示排名」决定。
/// 以前两处开关各管一套，总开关打开但块关闭时客户看不到排名，界面上却显示"已开启"。
- (void)syncRankBlocks {
    if (self.cfg.noticeBlocks.count > 0) {
        NSMutableArray *out = [NSMutableArray arrayWithCapacity:self.cfg.noticeBlocks.count];
        for (NSDictionary *b in self.cfg.noticeBlocks) {
            if ([b[@"key"] isEqualToString:@"rank"]) {
                NSMutableDictionary *m = [b mutableCopy];
                m[@"enabled"] = @(self.cfg.showRankInNotice);
                [out addObject:m];
            } else {
                [out addObject:b];
            }
        }
        self.cfg.noticeBlocks = out;
    }
    if (self.cfg.subNoticeBlocks.count > 0) {
        NSMutableArray *out = [NSMutableArray arrayWithCapacity:self.cfg.subNoticeBlocks.count];
        for (NSDictionary *b in self.cfg.subNoticeBlocks) {
            if ([b[@"key"] isEqualToString:@"rank"]) {
                NSMutableDictionary *m = [b mutableCopy];
                m[@"enabled"] = @(self.cfg.showRankInNotice);
                [out addObject:m];
            } else {
                [out addObject:b];
            }
        }
        self.cfg.subNoticeBlocks = out;
    }
}

- (void)switchChanged:(UISwitch *)sw {
    switch (sw.tag) {
        case 300: self.cfg.autoFillNotice = sw.on; [self.cfg save]; break;
        case 301: self.cfg.showRankInNotice = sw.on; [self syncRankBlocks]; [self.cfg save]; [self.tableView reloadData]; break;
        case 302: self.cfg.showUpgradeReminder = sw.on; [self.cfg save]; break;
        case 303: self.cfg.clearCommandInput = sw.on; [self.cfg save]; break;
        case 0:   self.cfg.swallowCommand = sw.on; [self.cfg save]; break;
        case 1:   self.cfg.showReceipt = sw.on; [self.cfg save]; break;
        case 2:   self.cfg.writeCSV = sw.on; [self.cfg save]; break;
        case 304: self.cfg.duplicateConfirm = sw.on; [self.cfg save]; break;
        case 305: self.cfg.testMode = sw.on; [self.cfg save]; break;
        case 307: self.cfg.interceptBeforeSend = sw.on; [self.cfg save]; break;
        case 308: self.cfg.inputReactive = sw.on; [self.cfg save]; break;
        case 310:
            self.cfg.showReferralCountInNotice = sw.on;
            if (![self.cfg save]) { self.cfg.showReferralCountInNotice = !sw.on; sw.on = !sw.on; }
            else [self.tableView reloadData];
            break;
        case 311:
            self.cfg.alwaysShowShippingBanner = sw.on;
            if (![self.cfg save]) { self.cfg.alwaysShowShippingBanner = !sw.on; sw.on = !sw.on; }
            else [self.tableView reloadData];
            break;
        case 312:
            self.cfg.showFreightBalanceInNotice = sw.on;
            if (![self.cfg save]) { self.cfg.showFreightBalanceInNotice = !sw.on; sw.on = !sw.on; }
            break;
        case 313:
            self.cfg.showFreightExpiryInNotice = sw.on;
            if (![self.cfg save]) { self.cfg.showFreightExpiryInNotice = !sw.on; sw.on = !sw.on; }
            break;
        case 314:
            self.cfg.showMemberLinkInNotice = sw.on;
            if (![self.cfg save]) { self.cfg.showMemberLinkInNotice = !sw.on; sw.on = !sw.on; }
            else [self.tableView reloadData];
            break;
        case 309: self.cfg.blockSpacing = sw.on; [self.cfg save]; break;
        default: {
            UIView *cursor = sw.superview;
            while (cursor && ![cursor isKindOfClass:[UITableViewCell class]]) cursor = cursor.superview;
            NSIndexPath *cellPath = [cursor isKindOfClass:[UITableViewCell class]]
                ? [self.tableView indexPathForCell:(UITableViewCell *)cursor] : nil;
            NSUInteger idx = (cellPath && [self realSectionForDisplay:cellPath.section] == 4)
                ? (NSUInteger)cellPath.row
                : (sw.tag >= 400 ? (NSUInteger)(sw.tag - 400) : NSNotFound);
            if (idx < self.cfg.customBlocks.count) {
                NSMutableArray *arr = [self.cfg.customBlocks mutableCopy];
                NSMutableDictionary *b = [arr[idx] mutableCopy];
                b[@"enabled"] = @(sw.on);
                arr[idx] = b;
                self.cfg.customBlocks = arr;
                [self.cfg save];
            }
            break;
        }
    }
}

- (void)requirePasswordThen:(void (^)(void))block {
    [[WXAppLock shared] verifyStrictlyWithCompletion:^(BOOL ok) {
        if (ok && block) dispatch_async(dispatch_get_main_queue(), block);
    }];
}

/// 按后台勾选决定是否要求密码：该动作未勾选保护则直接执行
- (void)requirePasswordForAction:(NSString *)actionKey then:(void (^)(void))block {
    if (![self.cfg isActionProtected:actionKey]) {
        if (block) block();
        return;
    }
    [self requirePasswordThen:block];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSInteger sec = [self realSectionForDisplay:indexPath.section], row = indexPath.row;
    BOOL titlePage = [self.settingsTitle isEqualToString:@"占位符文案"];
    row = titlePage ? self.noticeTitleRows[indexPath.section][row].integerValue : [self settingsRowForDisplay:row section:sec];

    if (sec == 0 && row == 1) {
        [self.navigationController pushViewController:[WXLevelCustomersVC new] animated:YES];
        return;
    }
    if (sec == 1 && row == 1) [self editPassword];
    else if (sec == 1 && row == 2) [self editPasswordProtection];
    else if (sec == 1 && row == 3) [self editCustomMallURL];
    else if (sec == 1 && row == 4) [self editCustomSyncAPIURL];
    else if (sec == 1 && row == 5) [self editSyncRepKey];
    else if (sec == 1 && row == 6) {
        if ([self.settingsTitle isEqualToString:@"数据与安全"]) [self openOrEditAdminURL];
        else [self openSectionOrderEditor];
    }
    else if (sec == 1 && row == 7 && [self.settingsTitle isEqualToString:@"数据与安全"]) {
        [self editPasswordGracePeriod];
    }
    else if (sec == 2 && row == 10) [self showCommandGuide];
    else if (sec == 2 && row == 9) [self editReferralRate];
    else if (sec == 2 && (row == 0 || (row >= 3 && row <= 6))) [self editTextFieldAtIndex:row];
    else if (sec == 3) {
        if (titlePage && row == 42) {
            [self pushEditorWithTitle:@"最高等级提示" text:self.cfg.topTierNotice
                tips:@"达到最高等级时显示。留空使用默认文案。" onSave:^(NSString *value) {
                    NSString *previous = self.cfg.topTierNotice;
                    self.cfg.topTierNotice = value;
                    if (![self.cfg save]) { self.cfg.topTierNotice = previous; [self simpleAlert:@"提示未保存。"]; }
                    [self.tableView reloadData];
                }];
            return;
        }
        if (!titlePage && (row == 40 || row == 41 || row == 43 || row == 44 || row == 45 || row == 47)) return;
        if (!titlePage && row == 48) { [self editMemberLinkTemplate]; return; }
        if (row >= 50) {
            NSArray *options = @[@(WXNoticeSalutationNickname), @(WXNoticeSalutationRemark), @(WXNoticeSalutationGender)];
            NSUInteger previous = self.cfg.salutationOptions;
            NSUInteger selected = previous ^ [options[row - 50] unsignedIntegerValue];
            if (!selected) { [self simpleAlert:@"请至少保留一种称呼方式。"]; return; }
            self.cfg.salutationOptions = selected;
            if (![self.cfg save]) {
                self.cfg.salutationOptions = previous;
                [self simpleAlert:@"称呼方式未保存，请重试。"];
            }
            [self.tableView reloadData];
        }
        else if (row >= 18) [self editNoticeFieldTitle:[WXSettings noticeFieldTitleTokens][row - 18]];
        else if (row == 17) [self.navigationController pushViewController:
            [[self class] editorForTitle:@"自定义展示" sections:@[@"自定义展示"]] animated:YES];
        else if (row == 16) [self editUpgradeTemplate:YES];
        else if (row == 15) [self editUpgradeTemplate:NO];
        else if (row == 14) [self editNoticeRankTitle];
        else if (row == 13) [self.navigationController pushViewController:
            [[self class] editorForTitle:@"占位符文案" sections:@[@"客户通知"]] animated:YES];
        else if (row == 12) [self chooseMemberNotice];
        else if (row == 1) [self editSalutationMode];
        else if (row == 2) [self editFallback];
        else if (row == 6) [self editTemplate:NO];
        else if (row == 7) [self editTemplate:YES];
        else if (row == 8) [self openBlocksEditor];
        else if (row == 9) [self previewTemplate];
        else if (row == 10) [self openTemplateLibrary];
    }
    else if (sec == 4) {
        if (row < self.cfg.customBlocks.count) [self editCustomBlockAtIndex:row];
        else [self editCustomBlockAtIndex:NSNotFound];
    }
    else if (sec == 5) {
        if (row == self.cfg.levels.count + 1) [self editUpgradeTemplate:NO];
        else if (row == self.cfg.levels.count + 2) [self editUpgradeTemplate:YES];
        else if (row == self.cfg.levels.count + 3) [self exportLevelsConfig];
        else if (row == self.cfg.levels.count + 4) [self importLevelsConfig];
        else [self editLevelAtIndex:(row == self.cfg.levels.count ? NSNotFound : row)];
    }
    else if (sec == 6) {
        if (row == 6) [self editDuplicateWindow];
    }
    else if (sec == 7) {
        switch (row) {
            case -7: [self showFullBackupMenu]; break;
            case -6: [self confirmFullResyncFromSettings]; break;
            case -5: [self confirmFactoryReset]; break;
            case -4: [self editAutoSyncSchedule]; break;
            case -3: [self confirmResetPullCursor]; break;
            case -2: [self runBidirectionalSyncFromSettings]; break;
            case -1: [self.navigationController pushViewController:[[self class] editorForTitle:@"开发者工具"
                sections:@[@"数据管理"]] animated:YES]; break;
            case 0: [self exportCSV]; break;
            case 1: [self exportText]; break;
            case 2: [self copyDataPath]; break;
            case 3: [self showBackupRestore]; break;
            case 4: [self confirmClearData]; break;
            case 5: [self confirmResetSettings]; break;
            case 6: [self restoreDefaultTemplates]; break;
            case 7: [self clearLogsAction]; break;
            case 8: [self exportSnapshot]; break;
            case 9: [self showExtensions]; break;
            case 10: [self showBridgeTips]; break;
            case 11: [self showRuntimeDiag]; break;
            default: {
                NSInteger idx = row - 12;
                if (idx >= 0) [WXPluginBridge runEntryAtIndex:(NSUInteger)idx from:self];
                break;
            }
        }
    }
    else if (sec == 8) {
        if (self.customersOnly) [self showLedgerAtIndex:row];
        else [self editCustomerAtIndex:row];
    }
    else if (sec == 9) {
        if ([self.settingsTitle isEqualToString:@"运行诊断"] && row == MIN(self.logs.count, (NSUInteger)3)) {
            if (!self.logs.count) { [self simpleAlert:@"暂无操作日志"]; return; }
            [self.navigationController pushViewController:[[self class] editorForTitle:@"操作日志"
                sections:@[@"操作日志"]] animated:YES];
        } else if ([self.settingsTitle isEqualToString:@"操作日志"] && row == MIN(self.logs.count, self.logPageLimit ?: 30)) {
            self.logPageLimit = (self.logPageLimit ?: 30) + 30;
            [self.tableView reloadData];
        } else if (row < self.logs.count) {
            NSDictionary *entry = self.logs[row];
            [self simpleAlert:[NSString stringWithFormat:@"%@ · %@\n\n%@",
                entry[@"date"] ?: @"", entry[@"action"] ?: @"", entry[@"detail"] ?: @""]];
        }
    }
}

- (void)manageCustomer:(UIButton *)sender {
    NSUInteger index = (NSUInteger)sender.tag;
    NSArray<NSString *> *list = [self customerList];
    if (index >= list.count) return;
    NSString *wxid = list[index];
    [self.navigationItem.searchController.searchBar resignFirstResponder];
    if (self.navigationItem.searchController.active) {
        self.navigationItem.searchController.active = NO;
    }
    [self editCustomerForWxid:wxid];
}

- (void)showLedgerAtIndex:(NSUInteger)index {
    if (index >= self.customers.count) return;
    NSString *wxid = self.customers[index];
    self.navigationItem.searchController.active = NO;
    [self.navigationController pushViewController:[[WXMemberCustomerVC alloc] initWithWxid:wxid] animated:YES];
}

#pragma mark - 密码

- (void)editPassword {
    BOOL has = [WXAppLock shared].isPasswordSet;
    // BUG 修复：已设置密码时，必须先验证旧密码才能进入修改流程
    if (has) {
        [self requirePasswordThen:^{
            [self presentPasswordEditorForChange:YES];
        }];
    } else {
        [self presentPasswordEditorForChange:NO];
    }
}

- (void)presentPasswordEditorForChange:(BOOL)isChange {
    __weak typeof(self) weakSelf = self;
    WXPasswordFormVC *form = [[WXPasswordFormVC alloc] initForChange:isChange onSaved:^{
        [weakSelf.tableView reloadData];
    }];
    if (self.navigationController) {
        [self.navigationController pushViewController:form animated:YES];
    } else {
        UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:form];
        [self presentViewController:nav animated:YES completion:nil];
    }
}

- (void)editCustomMallURL {
    [self requirePasswordForAction:@"editSettings" then:^{
        UIAlertController *alert = [WXMemberUI alertControllerWithTitle:@"客户页网址（#会员）"
            message:@"#会员 发送的专链由商城同步接口返回，客户首次登录需输入商城统一密码；留空则恢复默认。\n若未单独设置同步接口地址，接口也会自动跟随此网址。"
            preferredStyle:UIAlertControllerStyleAlert];
        [alert addTextFieldWithConfigurationHandler:^(UITextField *tf) {
            tf.placeholder = @"如 https://zyibo.cn";
            tf.text = [WXSyncService currentMallURL];
            tf.keyboardType = UIKeyboardTypeURL;
            tf.clearButtonMode = UITextFieldViewModeWhileEditing;
        }];
        __weak typeof(self) weakSelf = self;
        [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [alert addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            [WXSyncService setCustomMallURL:alert.textFields.firstObject.text];
            [weakSelf.tableView reloadData];
        }]];
        [self presentViewController:alert animated:YES completion:nil];
    }];
}

- (void)editCustomSyncAPIURL {
    [self requirePasswordForAction:@"editSettings" then:^{
        UIAlertController *alert = [WXMemberUI alertControllerWithTitle:@"同步接口地址"
            message:@"数据同步与获取专链使用的后端地址（通常为 客户页网址 + /api/v1）；留空则自动跟随客户页网址。"
            preferredStyle:UIAlertControllerStyleAlert];
        [alert addTextFieldWithConfigurationHandler:^(UITextField *tf) {
            tf.placeholder = @"如 https://zyibo.cn/api/v1";
            tf.text = [WXSyncService currentSyncAPIBaseURL];
            tf.keyboardType = UIKeyboardTypeURL;
            tf.clearButtonMode = UITextFieldViewModeWhileEditing;
        }];
        __weak typeof(self) weakSelf = self;
        [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [alert addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            [WXSyncService setCustomSyncAPIBaseURL:alert.textFields.firstObject.text];
            [weakSelf.tableView reloadData];
        }]];
        [self presentViewController:alert animated:YES completion:nil];
    }];
}

- (void)openOrEditAdminURL {
    UIAlertController *sheet = [WXMemberUI alertControllerWithTitle:@"网页管理后台"
        message:[WXSyncService currentAdminURL]
        preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) weakSelf = self;
    [sheet addAction:[UIAlertAction actionWithTitle:@"🌐 立即打开网页管理后台" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [WXSyncService presentAdminPanelFrom:weakSelf];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"修改网页后台网址" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [weakSelf requirePasswordForAction:@"editSettings" then:^{
            UIAlertController *alert = [WXMemberUI alertControllerWithTitle:@"网页管理后台网址"
                message:@"点击「网页管理后台」入口及手机端清空云端数据时将使用此网址；留空则恢复默认。"
                preferredStyle:UIAlertControllerStyleAlert];
            [alert addTextFieldWithConfigurationHandler:^(UITextField *tf) {
                tf.placeholder = @"如 https://admin.zyibo.cn";
                tf.text = [WXSyncService currentAdminURL];
                tf.keyboardType = UIKeyboardTypeURL;
                tf.clearButtonMode = UITextFieldViewModeWhileEditing;
            }];
            [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
            [alert addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
                [WXSyncService setCustomAdminURL:alert.textFields.firstObject.text];
                [weakSelf.tableView reloadData];
            }]];
            [weakSelf presentViewController:alert animated:YES completion:nil];
        }];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = self.tableView;
    sheet.popoverPresentationController.sourceRect = self.tableView.bounds;
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)editAutoSyncSchedule {
    UIAlertController *sheet = [WXMemberUI alertControllerWithTitle:@"自动同步与全量校对"
        message:@"前台运行时按周期自动静默双向同步和全量校对，无需频繁手动操作。"
        preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) weakSelf = self;
    [sheet addAction:[UIAlertAction actionWithTitle:@"设置自动双向同步频率" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        UIAlertController *ac = [WXMemberUI alertControllerWithTitle:@"自动双向同步频率" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
        NSArray<NSNumber *> *opts = @[@0, @1, @5, @15, @30, @60];
        NSArray<NSString *> *labels = @[@"关闭（仅手动）", @"每 1 分钟", @"每 5 分钟（推荐）", @"每 15 分钟", @"每 30 分钟", @"每 60 分钟"];
        for (NSUInteger i = 0; i < opts.count; i++) {
            NSInteger v = opts[i].integerValue;
            NSString *t = (v == weakSelf.cfg.autoSyncIntervalMinutes) ? [NSString stringWithFormat:@"✓ %@", labels[i]] : labels[i];
            [ac addAction:[UIAlertAction actionWithTitle:t style:UIAlertActionStyleDefault handler:^(UIAlertAction *b) {
                weakSelf.cfg.autoSyncIntervalMinutes = v;
                [weakSelf.cfg save];
                [weakSelf.tableView reloadData];
            }]];
        }
        [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        ac.popoverPresentationController.sourceView = weakSelf.tableView;
        ac.popoverPresentationController.sourceRect = weakSelf.tableView.bounds;
        [weakSelf presentViewController:ac animated:YES completion:nil];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"设置定时全量校对周期" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        UIAlertController *ac = [WXMemberUI alertControllerWithTitle:@"定时全量校对周期" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
        NSArray<NSNumber *> *opts = @[@0, @12, @24, @72, @168];
        NSArray<NSString *> *labels = @[@"关闭（仅手动）", @"每 12 小时", @"每 24 小时（推荐）", @"每 3 天", @"每 7 天"];
        for (NSUInteger i = 0; i < opts.count; i++) {
            NSInteger v = opts[i].integerValue;
            NSString *t = (v == weakSelf.cfg.autoResyncIntervalHours) ? [NSString stringWithFormat:@"✓ %@", labels[i]] : labels[i];
            [ac addAction:[UIAlertAction actionWithTitle:t style:UIAlertActionStyleDefault handler:^(UIAlertAction *b) {
                weakSelf.cfg.autoResyncIntervalHours = v;
                [weakSelf.cfg save];
                [weakSelf.tableView reloadData];
            }]];
        }
        [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        ac.popoverPresentationController.sourceView = weakSelf.tableView;
        ac.popoverPresentationController.sourceRect = weakSelf.tableView.bounds;
        [weakSelf presentViewController:ac animated:YES completion:nil];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"立即手动全量重推全部账本" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        [weakSelf confirmFullResyncFromSettings];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = self.tableView;
    sheet.popoverPresentationController.sourceRect = self.tableView.bounds;
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)editSyncRepKey {
    [self requirePasswordForAction:@"editSettings" then:^{
        UIAlertController *alert = [WXMemberUI alertControllerWithTitle:@"设置同步密钥"
            message:@"请输入商城后端给本机分配的同步密钥，只保存在本机钥匙串中，不会上传或记录。"
            preferredStyle:UIAlertControllerStyleAlert];
        [alert addTextFieldWithConfigurationHandler:^(UITextField *tf) {
            tf.placeholder = @"同步密钥";
            tf.secureTextEntry = YES;
        }];
        __weak typeof(self) weakSelf = self;
        [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [alert addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            NSString *key = [alert.textFields.firstObject.text stringByTrimmingCharactersInSet:
                [NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if (key.length == 0) return;
            [[WXSyncService sharedService] setRepKey:key];
            [weakSelf.tableView reloadData];
        }]];
        [self presentViewController:alert animated:YES completion:nil];
    }];
}

#pragma mark - 密码保护范围 / 客户管理 / 模板恢复 / 日志清除


- (void)editPasswordGracePeriod {
    UIAlertController *ac = [WXMemberUI alertControllerWithTitle:@"管理密码免密时长"
        message:@"输一次密码后在此时间内进工作台免重复验证；切回后台立即锁定，删除/清空/批量运费等高危操作仍强制二次输密。"
        preferredStyle:UIAlertControllerStyleActionSheet];
    NSArray<NSNumber *> *opts = @[@0, @5, @15, @30, @60];
    NSArray<NSString *> *labels = @[@"关闭（每次都需要验证）", @"5 分钟", @"15 分钟（推荐）", @"30 分钟", @"60 分钟"];
    NSInteger cur = [WXAppLock shared].sessionGraceMinutes;
    __weak typeof(self) weakSelf = self;
    for (NSUInteger i = 0; i < opts.count; i++) {
        NSInteger val = opts[i].integerValue;
        NSString *t = (val == cur) ? [NSString stringWithFormat:@"✓ %@", labels[i]] : labels[i];
        [ac addAction:[UIAlertAction actionWithTitle:t style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            [WXAppLock shared].sessionGraceMinutes = val;
            [weakSelf.tableView reloadData];
        }]];
    }
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    ac.popoverPresentationController.sourceView = self.view;
    ac.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds), 1, 1);
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)editPasswordProtection {
    __weak typeof(self) weakSelf = self;
    WXProtectionScopeVC *vc = [[WXProtectionScopeVC alloc] initWithSettings:self.cfg onChange:^{
        [weakSelf.tableView reloadData];
    }];
    if (self.navigationController) {
        [self.navigationController pushViewController:vc animated:YES];
    } else {
        UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
        [self presentViewController:nav animated:YES completion:nil];
    }
}

- (void)restoreDefaultTemplates {
    [self requirePasswordForAction:@"editSettings" then:^{
        [self.cfg restoreDefaultTemplates];
        [self simpleAlert:@"客户通知模板已恢复为最新版文案"];
        [self.tableView reloadData];
    }];
}

- (void)clearLogsAction {
    [self requirePasswordForAction:@"clearLog" then:^{
        UIAlertController *ac = [WXMemberUI alertControllerWithTitle:@"清除操作日志"
                                                                    message:@"确定清空全部操作记录吗？此操作不可撤销。"
                                                             preferredStyle:UIAlertControllerStyleAlert];
        [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [ac addAction:[UIAlertAction actionWithTitle:@"确认清除" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
            [[WXPointsStore sharedStore] clearOperationLogs];
            [self reloadLogs];
            [self.tableView reloadData];
        }]];
        [self presentViewController:ac animated:YES completion:nil];
    }];
}

- (void)editCustomerAtIndex:(NSUInteger)index {
    NSArray<NSString *> *list = [self customerList];
    if (index >= list.count) return;
    [self editCustomerForWxid:list[index]];
}

- (void)editCustomerForWxid:(NSString *)wxid {
    if (!wxid.length) return;
    WXPointsStore *store = [WXPointsStore sharedStore];
    NSString *curName = [store aliasForWxid:wxid];
    NSString *curTags = [[store tagsForWxid:wxid] componentsJoinedByString:@"，"];

    UIAlertController *ac = [WXMemberUI alertControllerWithTitle:@"编辑客户"
                                                                message:[NSString stringWithFormat:@"识别码：%@", wxid]
                                                         preferredStyle:UIAlertControllerStyleAlert];
    NSArray *quickNotes = self.cfg.quickNotes ?: @[];
    NSArray *tagPresets = self.cfg.customerTags ?: @[];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.text = curName; tf.placeholder = @"客户名称/备注名（留空则恢复微信名）";
        if (quickNotes.count > 0) tf.inputAccessoryView = [[WXQuickNoteBar alloc] initWithNotes:quickNotes target:tf];
    }];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.text = curTags; tf.placeholder = @"标签，多个用逗号分隔（下方可一键选预设）";
        if (tagPresets.count > 0) tf.inputAccessoryView = [[WXQuickNoteBar alloc] initWithNotes:tagPresets target:tf];
    }];
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSString *name = [ac.textFields[0].text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] ?: @"";
        NSString *tagsText = ac.textFields[1].text ?: @"";
        NSArray *tags = [self splitWords:tagsText];
        [store setAlias:name forWxid:wxid];
        [store setTags:tags forWxid:wxid];
        [self reloadCustomers];
        [self.tableView reloadData];
    }]];
    // v0.9：客户主动查询的权限开关（默认关，老板逐个授权）
    BOOL allowed = [store queryAllowedForWxid:wxid];
    [ac addAction:[UIAlertAction actionWithTitle:(allowed ? @"查询权限：已授权（点此关闭）" : @"查询权限：未授权（点此开启）")
                                          style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [store setQueryAllowed:!allowed forWxid:wxid];
        [self performSelector:@selector(showCustomerPermissionTip:) withObject:@(!allowed) afterDelay:0.1];
        [self.tableView reloadData];
    }]];
    // v0.9：合并重复客户（修复同一人被记成占位+真实两条）
    [ac addAction:[UIAlertAction actionWithTitle:@"合并到其他客户…" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        [self performSelector:@selector(showMergePickerForWxid:) withObject:wxid afterDelay:0.1];
    }]];
    // 删除客户：清掉 0 分占位/不再需要的客户，不再占列表位置
    [ac addAction:[UIAlertAction actionWithTitle:@"删除该客户…" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        [self performSelector:@selector(confirmDeleteCustomer:) withObject:wxid afterDelay:0.1];
    }]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)showCustomerPermissionTip:(NSNumber *)allowedNum {
    BOOL allowed = [allowedNum boolValue];
    [self simpleAlert:allowed
        ? @"该客户发 #查询 后，你可以复制余额和等级，再发给客户。"
        : @"该客户的查询权限已关闭。"];
}

/// 弹出客户列表，选择把 sourceWxid 合并到哪个目标客户
- (void)showMergePickerForWxid:(NSString *)sourceWxid {
    WXPointsStore *store = [WXPointsStore sharedStore];
    NSArray *all = [store allWxidsSortedByPoints];
    NSMutableArray *targets = [NSMutableArray array];
    for (NSString *w in all) if (![w isEqualToString:sourceWxid]) [targets addObject:w];
    if (targets.count == 0) {
        [self simpleAlert:@"没有其他客户可合并。"]; return;
    }
    UIAlertController *sheet = [WXMemberUI alertControllerWithTitle:@"合并到哪个客户？"
                                                                  message:@"源客户的积分/米数/流水/标签会并入目标，源客户删除。合并前自动备份。"
                                                           preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSString *w in targets) {
        NSString *label = [NSString stringWithFormat:@"%@（%ld米/%ld分）",
                           [store aliasForWxid:w], (long)[store metersForWxid:w], (long)[store pointsForWxid:w]];
        [sheet addAction:[UIAlertAction actionWithTitle:label style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            BOOL ok = [store mergeWxid:sourceWxid intoWxid:w];
            [self performSelector:@selector(showMergeResult:) withObject:@(ok) afterDelay:0.1];
            [self reloadCustomers];
            [self.tableView reloadData];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = self.tableView;
    sheet.popoverPresentationController.sourceRect = CGRectMake(0, 120, 1, 1);
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)showMergeResult:(NSNumber *)okNum {
    [self simpleAlert:[okNum boolValue]
        ? @"本机客户、账本与运费已合并。请在工作台查看商城同步状态。"
        : @"本机合并未完成，请核对客户和设备存储状态。"];
}

/// 删除单个客户：二次确认 + 自动备份，避免误触把占位客户和真实客户一起清掉前没有退路
- (void)confirmDeleteCustomer:(NSString *)wxid {
    if (wxid.length == 0) return;
    WXPointsStore *store = [WXPointsStore sharedStore];
    NSString *name = [store aliasForWxid:wxid] ?: wxid;
    UIAlertController *ac = [WXMemberUI alertControllerWithTitle:@"删除客户"
        message:[NSString stringWithFormat:@"确定删除「%@」吗？\n\n本机的积分、米数、流水、备注和未发出的队列会一起删除（商城保留历史，重新下单并同步后会接回原流水）。\n删除前会自动备份，可在「数据与安全 → 备份管理」找回。", name]
        preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:@"确认删除" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        BOOL ok = [store deleteWxid:wxid];
        if (ok) {
            [self reloadCustomers];
            [self.tableView reloadData];
        }
        [self performSelector:@selector(showDeleteResult:) withObject:@(ok) afterDelay:0.1];
    }]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)showDeleteResult:(NSNumber *)okNum {
    [self simpleAlert:[okNum boolValue]
        ? @"已删除该客户，列表已刷新。删除前已自动备份，需要找回请用「从备份恢复」。"
        : @"删除未完成，请检查关联订单、待同步事务及备份空间。"];
}

#pragma mark - 数据管理

- (void)shareFileAtPath:(NSString *)path {
    if (!path.length || ![[NSFileManager defaultManager] fileExistsAtPath:path]) {
        [self simpleAlert:@"导出失败，文件未生成"]; return;
    }
    NSURL *url = [NSURL fileURLWithPath:path];
    UIActivityViewController *av = [[UIActivityViewController alloc] initWithActivityItems:@[url]
                                                                      applicationActivities:nil];
    if ([av respondsToSelector:@selector(popoverPresentationController)]) {
        av.popoverPresentationController.sourceView = self.tableView;
    }
    [self presentViewController:av animated:YES completion:nil];
}

- (void)runBidirectionalSyncFromSettings {
    WXSyncService *sync = [WXSyncService sharedService];
    if (![sync hasRepKey]) {
        [self simpleAlert:@"请先在上方「同步密钥」里配置密钥后再同步。"];
        return;
    }
    __weak typeof(self) weakSelf = self;
    [sync bidirectionalSyncWithCompletion:^(NSDictionary *result, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        [self reloadLogs];
        [self.tableView reloadData];
        BOOL eventsOK = [result[@"eventsOK"] boolValue] && [result[@"mergesOK"] boolValue];
        BOOL pullOK = eventsOK && !error && result[@"pulledApplied"] != nil;
        NSUInteger pulled = [result[@"pulledApplied"] unsignedIntegerValue];
        NSString *msg = [NSString stringWithFormat:@"上传%@ · 拉取%@（本次新增入账 %lu 笔）%@",
            eventsOK ? @"成功" : @"失败",
            pullOK ? @"成功" : @"失败",
            (unsigned long)pulled,
            error.localizedDescription.length ? [NSString stringWithFormat:@"\n%@", error.localizedDescription] : @""];
        [self simpleAlert:msg];
    }];
}

- (void)confirmFullResyncFromSettings {
    WXSyncService *sync = [WXSyncService sharedService];
    if (![sync hasRepKey]) {
        [self simpleAlert:@"请先在上方「同步密钥」里配置密钥后再全量重推。"];
        return;
    }
    UIAlertController *confirm = [WXMemberUI alertControllerWithTitle:@"全量重推本机全部账本"
        message:@"将本机全部客户的订单与资料按 100 条一批重新推给云端后端（后端按记录 ID 自动去重，绝不会重复记账）。\n\n适合清空云端或更换手机后恢复线上数据，确定开始吗？"
        preferredStyle:UIAlertControllerStyleAlert];
    [confirm addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    __weak typeof(self) weakSelf = self;
    [confirm addAction:[UIAlertAction actionWithTitle:@"确认全量重推" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        UIAlertController *loading = [WXMemberUI alertControllerWithTitle:@"正在全量重推…"
            message:@"正在整理并推送本机全部客户账本，请稍候"
            preferredStyle:UIAlertControllerStyleAlert];
        [weakSelf presentViewController:loading animated:YES completion:^{
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                NSArray *events = [[WXPointsStore sharedStore] allSyncEvents];
                dispatch_async(dispatch_get_main_queue(), ^{
                    [[WXSyncService sharedService] resyncAllEvents:events completion:^(NSDictionary *result, NSError *error) {
                        [loading dismissViewControllerAnimated:YES completion:^{
                            __strong typeof(weakSelf) self = weakSelf;
                            if (!self) return;
                            [self reloadLogs];
                            [self.tableView reloadData];
                            NSUInteger pushed = [result[@"pushed"] unsignedIntegerValue];
                            NSUInteger failed = [result[@"failed"] unsignedIntegerValue];
                            NSUInteger total = [result[@"total"] unsignedIntegerValue];
                            NSString *title = error ? @"全量重推未完成" : @"全量重推完成";
                            NSString *msg = [NSString stringWithFormat:@"共 %lu 条记录，成功 %lu 条，失败 %lu 条。%@",
                                (unsigned long)total, (unsigned long)pushed, (unsigned long)failed,
                                error.localizedDescription.length ? [NSString stringWithFormat:@"\n%@", error.localizedDescription] : @""];
                            UIAlertController *done = [WXMemberUI alertControllerWithTitle:title
                                message:msg preferredStyle:UIAlertControllerStyleAlert];
                            [done addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];
                            [self presentViewController:done animated:YES completion:nil];
                        }];
                    }];
                });
            });
        }];
    }]];
    [self presentViewController:confirm animated:YES completion:nil];
}

- (void)confirmResetPullCursor {
    [self requirePasswordForAction:@"editSettings" then:^{
        UIAlertController *ac = [WXMemberUI alertControllerWithTitle:@"重置云端拉取游标"
            message:@"适合切换新商城域名后重绑，或从头重新核对商城兑换与奖励事件。本机已入账记录按唯一 ID 自动去重，绝不会重复扣分。\n\n确定重置吗？"
            preferredStyle:UIAlertControllerStyleAlert];
        [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [ac addAction:[UIAlertAction actionWithTitle:@"确定重置" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
            NSError *resetErr = nil;
            if (![[WXPointsStore sharedStore] resetCloudCheckpointsForSourceRebind:&resetErr]) {
                [self simpleAlert:resetErr.localizedDescription ?: @"重置拉取游标失败"];
                return;
            }
            [[WXSyncService sharedService] resetPullCursor];
            [self.tableView reloadData];
            [self simpleAlert:@"已重置拉取游标并绑定当前接口地址，点击「立即双向同步」即可拉取。"];
        }]];
        [self presentViewController:ac animated:YES completion:nil];
    }];
}

- (void)exportCSV {
    [self requirePasswordForAction:@"export" then:^{
        __weak typeof(self) weakSelf = self;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            NSString *p = [[WXPointsStore sharedStore] exportCSVPath];
            dispatch_async(dispatch_get_main_queue(), ^{
                [weakSelf shareFileAtPath:p];
            });
        });
    }];
}

- (void)exportText {
    [self requirePasswordForAction:@"export" then:^{
        __weak typeof(self) weakSelf = self;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            NSString *p = [[WXPointsStore sharedStore] exportTextPath];
            dispatch_async(dispatch_get_main_queue(), ^{
                [weakSelf shareFileAtPath:p];
            });
        });
    }];
}

- (void)copyDataPath {
    NSString *dir = [[WXPointsStore sharedStore] dataDirectory];
    [UIPasteboard generalPasteboard].string = dir;
    [self simpleAlert:[NSString stringWithFormat:@"路径已复制：\n%@", dir]];
}


- (void)showFullBackupMenu {
    UIAlertController *sheet = [WXMemberUI alertControllerWithTitle:@"全量打包备份与迁移"
        message:@"卸载、换签或换手机前，请把加密备份保存到微信以外的「文件」。包含账本、运费、跟进记录、等级和通知文案。商城同步无法代替这份备份。"
        preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) weakSelf = self;
    [sheet addAction:[UIAlertAction actionWithTitle:@"一键导出全量备份包（.wxbackup）" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [weakSelf exportFullBackupPackage];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"从 .wxbackup 文件导入还原…" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        [weakSelf importFullBackupPackage];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = self.tableView;
    sheet.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(self.tableView.bounds), 220, 1, 1);
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)exportFullBackupPackage {
    [self requirePasswordForAction:@"export" then:^{
        [self requestBackupPasswordForExport:YES message:@"密码至少 8 个字符。恢复时需要同一密码，请妥善保管。" action:^(NSString *password) {
            NSError *err = nil;
            NSString *path = [[WXPointsStore sharedStore] exportFullBackupPackageWithPassword:password error:&err];
            if (!path.length) {
                [self simpleAlert:err.localizedDescription ?: @"打包备份失败，请重试。"];
                return;
            }
            UIActivityViewController *share = [[UIActivityViewController alloc]
                initWithActivityItems:@[[NSURL fileURLWithPath:path]] applicationActivities:nil];
            share.popoverPresentationController.sourceView = self.tableView;
            share.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(self.tableView.bounds), 220, 1, 1);
            share.completionWithItemsHandler = ^(UIActivityType type, BOOL completed, NSArray *items, NSError *shareError) {
                [NSFileManager.defaultManager removeItemAtPath:path error:nil];
            };
            [self presentViewController:share animated:YES completion:nil];
        }];
    }];
}

- (void)requestBackupPasswordForExport:(BOOL)exporting message:(NSString *)message action:(void (^)(NSString *))action {
    UIAlertController *prompt = [WXMemberUI alertControllerWithTitle:exporting ? @"设置备份密码" : @"确认导入全量备份"
        message:message preferredStyle:UIAlertControllerStyleAlert];
    [prompt addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.secureTextEntry = YES;
        field.placeholder = @"备份密码";
    }];
    if (exporting) {
        [prompt addTextFieldWithConfigurationHandler:^(UITextField *field) {
            field.secureTextEntry = YES;
            field.placeholder = @"再次输入密码";
        }];
    }
    __weak typeof(self) weakSelf = self;
    __weak UIAlertController *weakPrompt = prompt;
    [prompt addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [prompt addAction:[UIAlertAction actionWithTitle:exporting ? @"加密导出" : @"确认导入"
        style:exporting ? UIAlertActionStyleDefault : UIAlertActionStyleDestructive handler:^(UIAlertAction *selected) {
        NSArray<UITextField *> *fields = weakPrompt.textFields;
        NSString *password = fields.firstObject.text ?: @"";
        BOOL valid = !exporting || (password.length >= 8 && [password isEqualToString:fields.lastObject.text]);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (valid) action(password);
            else [weakSelf simpleAlert:@"请输入至少 8 个字符的密码，并确保两次输入一致。"];
        });
    }]];
    [self presentViewController:prompt animated:YES completion:nil];
}

- (void)importFullBackupPackage {
    [self requirePasswordForAction:@"restore" then:^{
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc]
            initWithDocumentTypes:@[@"public.data", @"public.item"]
                           inMode:UIDocumentPickerModeImport];
#pragma clang diagnostic pop
        picker.delegate = self;
        picker.allowsMultipleSelection = NO;
        [self presentViewController:picker animated:YES completion:nil];
    }];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *url = urls.firstObject;
    if (!url) return;
    __weak typeof(self) weakSelf = self;
    dispatch_block_t showConfirm = ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || !s.viewIfLoaded.window) return;
        NSString *message = [NSString stringWithFormat:@"备份文件：%@\n导入会覆盖本机插件账本、运费、复购与备份内配置。旧版明文包可留空密码，仅允许离线恢复。", url.lastPathComponent ?: @"backup.wxbackup"];
        [s requestBackupPasswordForExport:NO message:message action:^(NSString *password) {
            NSError *err = nil;
            BOOL ok = [[WXPointsStore sharedStore] importFullBackupPackageFromURL:url password:password error:&err];
            if (ok) {
                [WXMemberUI showToast:@"全量备份已导入，全部数据已刷新"];
                [weakSelf.tableView reloadData];
            } else {
                [weakSelf simpleAlert:err.localizedDescription ?: @"导入失败，请确认文件为有效的 .wxbackup 备份包。"];
            }
        }];
    };
    if (controller.presentingViewController) {
        [controller dismissViewControllerAnimated:YES completion:showConfirm];
    } else {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.20 * NSEC_PER_SEC)), dispatch_get_main_queue(), showConfirm);
    }
}

- (void)showBackupRestore {
    [self requirePasswordForAction:@"restore" then:^{
        NSArray *files = [[WXPointsStore sharedStore] backupFiles];
        if (files.count == 0) { [self simpleAlert:@"暂无备份"]; return; }
        UIAlertController *ac = [WXMemberUI alertControllerWithTitle:@"备份管理"
                                                                    message:[NSString stringWithFormat:@"共 %lu 份备份（时间倒序，最多保留 10 份）", (unsigned long)files.count]
                                                             preferredStyle:UIAlertControllerStyleActionSheet];
        [ac addAction:[UIAlertAction actionWithTitle:@"恢复备份…" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            [self pickBackupFileForDelete:NO];
        }]];
        [ac addAction:[UIAlertAction actionWithTitle:@"删除备份…" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
            [self pickBackupFileForDelete:YES];
        }]];
        [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        ac.popoverPresentationController.sourceView = self.tableView;
        [self presentViewController:ac animated:YES completion:nil];
    }];
}

/// 备份文件选择（恢复 / 删除二选一）。删除需再确认，且删除后自动返回刷新。
- (void)pickBackupFileForDelete:(BOOL)forDelete {
    NSArray *files = [[WXPointsStore sharedStore] backupFiles];
    if (files.count == 0) { [self simpleAlert:@"暂无备份"]; return; }
    UIAlertController *ac = [WXMemberUI alertControllerWithTitle:forDelete ? @"删除哪个备份" : @"恢复哪个备份"
                                                                message:forDelete ? @"删除的是备份文件本身，当前数据不受影响"
                                                                                  : @"恢复会覆盖当前数据（恢复前会自动备份当前版本）"
                                                         preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSString *f in files) {
        [ac addAction:[UIAlertAction actionWithTitle:f
                                                style:forDelete ? UIAlertActionStyleDestructive : UIAlertActionStyleDefault
                                              handler:^(UIAlertAction *a) {
            if (!forDelete) {
                BOOL ok = [[WXPointsStore sharedStore] restoreFromBackup:f];
                [self simpleAlert:ok ? @"恢复成功" : @"恢复失败。已有历史订单时，请使用加密全量备份。"];
                [self reloadLogs];
                [self reloadCustomers];
                [self.tableView reloadData];
                return;
            }
            UIAlertController *cf = [WXMemberUI alertControllerWithTitle:@"确认删除备份"
                                                                        message:[NSString stringWithFormat:@"「%@」删除后无法找回，确定删除？", f]
                                                                 preferredStyle:UIAlertControllerStyleAlert];
            [cf addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
            [cf addAction:[UIAlertAction actionWithTitle:@"删除" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) {
                BOOL ok = [[WXPointsStore sharedStore] deleteBackupFile:f];
                [self simpleAlert:ok ? @"备份已删除" : @"删除失败"];
                [self reloadLogs];
                [self.tableView reloadData];
            }]];
            [self presentViewController:cf animated:YES completion:nil];
        }]];
    }
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    ac.popoverPresentationController.sourceView = self.tableView;
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)confirmClearData {
    [self requirePasswordForAction:@"clearData" then:^{
        UIAlertController *ac = [WXMemberUI alertControllerWithTitle:@"⚠️ 清空所有积分数据"
                                                                    message:@"这会删除本机全部客户的积分、米数和流水（不会删除云端商城历史数据，同时会清空待传队列并重置拉取游标）。备份保存成功后才会清空。\n\n请输入「清空」二字确认："
                                                             preferredStyle:UIAlertControllerStyleAlert];
        [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) { tf.placeholder = @"输入 清空"; }];
        [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [ac addAction:[UIAlertAction actionWithTitle:@"确认清空" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
            if (![ac.textFields.firstObject.text isEqualToString:@"清空"]) {
                [self simpleAlert:@"输入不匹配，已取消"]; return;
            }
            BOOL cleared = [[WXPointsStore sharedStore] clearAllData];
            [self reloadLogs];
            [self reloadCustomers];
            [self.tableView reloadData];
            [self simpleAlert:cleared ? @"已清空，可从备份恢复" : @"清空未执行。原账本已保留，关联历史订单需要随全量备份处理。"];
        }]];
        [self presentViewController:ac animated:YES completion:nil];
    }];
}

- (void)confirmFactoryReset {
    [self requirePasswordForAction:@"clearData" then:^{
        UIAlertController *sheet = [WXMemberUI alertControllerWithTitle:@"⚠️ 一键清理所有数据（恢复出厂）"
            message:@"彻底抹掉本机所有客户账本、历史备份、操作日志、复购跟进/人设/话术、同步密钥及全部插件设置（不可恢复）。请选择清理范围："
            preferredStyle:UIAlertControllerStyleActionSheet];
        __weak typeof(self) weakSelf = self;
        [sheet addAction:[UIAlertAction actionWithTitle:@"仅彻底清空本机所有数据" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
            UIAlertController *ac = [WXMemberUI alertControllerWithTitle:@"确认恢复出厂（仅本机）"
                message:@"此操作不可恢复，不会删除云端数据。\n请输入「彻底清空」四字确认："
                preferredStyle:UIAlertControllerStyleAlert];
            [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) { tf.placeholder = @"输入 彻底清空"; }];
            [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
            [ac addAction:[UIAlertAction actionWithTitle:@"确认彻底清空" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *b) {
                if (![ac.textFields.firstObject.text isEqualToString:@"彻底清空"]) {
                    [weakSelf simpleAlert:@"输入不匹配，已取消"]; return;
                }
                BOOL ok = [[WXPointsStore sharedStore] factoryResetAllLocalData];
                [weakSelf reloadLogs];
                [weakSelf reloadCustomers];
                [weakSelf.tableView reloadData];
                [weakSelf simpleAlert:ok ? @"本机全部数据与配置已彻底清空并恢复出厂" : @"清理过程中出现异常，请重试"];
            }]];
            [weakSelf presentViewController:ac animated:YES completion:nil];
        }]];
        [sheet addAction:[UIAlertAction actionWithTitle:@"清空本机 + 云端全部客户与流水" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
            UIAlertController *ac = [WXMemberUI alertControllerWithTitle:@"⚠️ 双端彻底清空（本机 + 云端）"
                message:@"将先验证网页后台管理员密码并清空云端全部客户、流水、勋章、专链与结算记录（保留商品、页面装修与客服密钥），云端成功后再彻底清空本机所有数据。\n\n管理员密码仅本次校验，绝不保存。"
                preferredStyle:UIAlertControllerStyleAlert];
            [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
                tf.placeholder = @"网页管理后台管理员密码";
                tf.secureTextEntry = YES;
            }];
            [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
                tf.placeholder = @"输入 彻底清空 确认";
            }];
            [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
            [ac addAction:[UIAlertAction actionWithTitle:@"验证并双端清空" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *b) {
                NSString *adminPw = ac.textFields.count > 0 ? (ac.textFields[0].text ?: @"") : @"";
                NSString *confirmTxt = ac.textFields.count > 1 ? (ac.textFields[1].text ?: @"") : @"";
                if (![confirmTxt isEqualToString:@"彻底清空"]) {
                    [weakSelf simpleAlert:@"确认词不是「彻底清空」，已取消"]; return;
                }
                if (!adminPw.length) {
                    [weakSelf simpleAlert:@"请输入网页管理后台的管理员密码"]; return;
                }
                UIAlertController *loading = [WXMemberUI alertControllerWithTitle:@"正在清空云端与本机…"
                    message:@"请稍候，正在校验管理员密码并清空云端客户与流水"
                    preferredStyle:UIAlertControllerStyleAlert];
                [weakSelf presentViewController:loading animated:YES completion:^{
                    [[WXSyncService sharedService] clearCloudCustomersWithAdminPassword:adminPw completion:^(BOOL ok, NSString *errMsg) {
                        [loading dismissViewControllerAnimated:YES completion:^{
                            if (!ok) {
                                [weakSelf simpleAlert:[NSString stringWithFormat:@"云端清空失败（本机数据未动）：\n%@", errMsg ?: @"请检查管理员密码与网络"]];
                                return;
                            }
                            BOOL localOK = [[WXPointsStore sharedStore] factoryResetAllLocalData];
                            [weakSelf reloadLogs];
                            [weakSelf reloadCustomers];
                            [weakSelf.tableView reloadData];
                            [weakSelf simpleAlert:localOK ? @"✅ 云端全部客户与流水、以及本机全部数据与配置均已彻底清空！" : @"云端已清空，但本机清理出现异常，请再试一次仅清空本机"];
                        }];
                    }];
                }];
            }]];
            [weakSelf presentViewController:ac animated:YES completion:nil];
        }]];
        [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        sheet.popoverPresentationController.sourceView = self.tableView;
        sheet.popoverPresentationController.sourceRect = self.tableView.bounds;
        [self presentViewController:sheet animated:YES completion:nil];
    }];
}

- (void)confirmResetSettings {
    [self requirePasswordForAction:@"resetSettings" then:^{
        UIAlertController *ac = [WXMemberUI alertControllerWithTitle:@"恢复默认设置"
                                                                    message:@"只重置指令、等级、开关等配置，积分数据不删除。确定吗？"
                                                             preferredStyle:UIAlertControllerStyleAlert];
        [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [ac addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
            [self.cfg resetDefaults];
            [self.tableView reloadData];
        }]];
        [self presentViewController:ac animated:YES completion:nil];
    }];
}

#pragma mark - 工具弹窗

- (void)simpleAlert:(NSString *)msg {
    UIAlertController *ac = [WXMemberUI alertControllerWithTitle:@"提示"
                                                                message:msg
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
    dispatch_async(dispatch_get_main_queue(), ^{
        [self presentViewController:ac animated:YES completion:nil];
    });
}

- (void)pushEditorWithTitle:(NSString *)title text:(NSString *)text tips:(NSString *)tips onSave:(void (^)(NSString *))onSave {
    WXTextEditorVC *editor = [WXTextEditorVC new];
    editor.editorTitle = title;
    editor.initialText = text ?: @"";
    editor.tips = tips;
    editor.onSave = onSave;
    [self.navigationController pushViewController:editor animated:YES];
}

#pragma mark - 客户通知编辑

- (void)editNoticeFieldTitle:(NSString *)token {
    UIAlertController *editor = [WXMemberUI alertControllerWithTitle:[NSString stringWithFormat:@"%@ 标题", token]
        message:@"设置该字段在通知里的标题。留空时使用模板原有排版。" preferredStyle:UIAlertControllerStyleAlert];
    [editor addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.text = self.cfg.noticeFieldTitles[token];
        field.placeholder = @"自定义标题";
    }];
    [editor addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    __weak UIAlertController *weakEditor = editor;
    [editor addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSString *value = [weakEditor.textFields.firstObject.text
            stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        NSDictionary *previous = self.cfg.noticeFieldTitles;
        NSMutableDictionary *titles = [previous mutableCopy] ?: [NSMutableDictionary dictionary];
        titles[token] = value.length ? value : nil;
        self.cfg.noticeFieldTitles = titles;
        if (![self.cfg save]) {
            self.cfg.noticeFieldTitles = previous;
            dispatch_async(dispatch_get_main_queue(), ^{ [self simpleAlert:@"标题未保存，请重试。"]; });
        }
        [self.tableView reloadData];
    }]];
    [self presentViewController:editor animated:YES completion:nil];
}

- (void)editNoticeRankTitle {
    UIAlertController *editor = [WXMemberUI alertControllerWithTitle:@"积分排名标题"
        message:@"填写「第 1 名」前面的标题。留空使用「积分排名」。" preferredStyle:UIAlertControllerStyleAlert];
    [editor addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.text = self.cfg.noticeRankTitle;
        field.placeholder = kWXDefaultNoticeRankTitle;
    }];
    [editor addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    __weak UIAlertController *weakEditor = editor;
    [editor addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSString *value = [weakEditor.textFields.firstObject.text
            stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        NSString *previous = self.cfg.noticeRankTitle;
        self.cfg.noticeRankTitle = value.length ? value : kWXDefaultNoticeRankTitle;
        if (![self.cfg save]) {
            self.cfg.noticeRankTitle = previous;
            dispatch_async(dispatch_get_main_queue(), ^{ [self simpleAlert:@"排名标题未保存，请重试。"]; });
        }
        [self.tableView reloadData];
    }]];
    [self presentViewController:editor animated:YES completion:nil];
}

- (void)editReferralRate {
    UIAlertController *editor = [WXMemberUI alertControllerWithTitle:@"每人推荐奖励"
        message:@"填写正整数，保存后用于新登记的推荐。" preferredStyle:UIAlertControllerStyleAlert];
    [editor addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.text = @(self.cfg.referralPointsPerPerson).stringValue;
        field.keyboardType = UIKeyboardTypeNumberPad;
    }];
    [editor addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    __weak UIAlertController *weakEditor = editor;
    [editor addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSString *text = weakEditor.textFields.firstObject.text ?: @"";
        if ([text rangeOfString:@"^[1-9][0-9]{0,8}$" options:NSRegularExpressionSearch].location == NSNotFound) {
            [self simpleAlert:@"请填写有效的正整数。"];
            return;
        }
        NSInteger previous = self.cfg.referralPointsPerPerson;
        self.cfg.referralPointsPerPerson = text.integerValue;
        if (![self.cfg save]) { self.cfg.referralPointsPerPerson = previous; [self simpleAlert:@"推荐奖励未保存。"]; }
        [self.tableView reloadData];
    }]];
    [self presentViewController:editor animated:YES completion:nil];
}

- (void)chooseMemberNotice {
    NSArray *titles = @[@"积分通知", @"推荐通知", @"兑换通知", @"退货通知"];
    NSArray *kinds = @[WXMemberCreditKind, WXMemberReferralKind, WXMemberRedemptionKind, WXMemberReturnKind];
    UIAlertController *picker = [WXMemberUI alertControllerWithTitle:@"选择业务通知" message:nil
        preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSUInteger index = 0; index < kinds.count; index++) {
        NSString *kind = kinds[index], *title = titles[index];
        [picker addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            dispatch_async(dispatch_get_main_queue(), ^{
                NSString *current = [self.cfg memberNoticeTemplateForKind:kind];
                NSString *tips = [NSString stringWithFormat:@"可用字段\n{称呼} {客户名} {等级} {本次积分} {本次米数} {当前积分}%@",
                    [kind isEqualToString:WXMemberReturnKind] ? @" {退货等级变化}" :
                    ([kind isEqualToString:WXMemberReferralKind] ? @" {本次推荐人数} {累计推荐人数} {每人推荐积分} {本次推荐积分}" : @"")];
                WXTextEditorVC *editor = [WXTextEditorVC new];
                editor.editorTitle = title;
                editor.initialText = current;
                editor.tips = tips;
                __weak WXTextEditorVC *source = editor;
                __weak WXSettings *settings = self.cfg;
                UIAction *previewAction = [UIAction actionWithTitle:@"预览通知" image:[UIImage systemImageNamed:@"eye"]
                    identifier:nil handler:^(UIAction *action) {
                    WXTextEditorVC *preview = [WXTextEditorVC new];
                    preview.editorTitle = [title stringByAppendingString:@"预览"];
                    preview.initialText = [settings previewMemberNoticeForKind:kind templateText:source.textView.text];
                    [preview loadViewIfNeeded];
                    preview.textView.editable = NO;
                    preview.navigationItem.rightBarButtonItem = nil;
                    [source.navigationController pushViewController:preview animated:YES];
                }];
                editor.editorMenu = [UIMenu menuWithTitle:@"" children:@[previewAction]];
                editor.saveValidatedText = ^BOOL(NSString *value) {
                    if (![value stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].length) return NO;
                    NSDictionary *previous = self.cfg.memberNoticeTemplates;
                    NSMutableDictionary *drafts = [previous mutableCopy] ?: [NSMutableDictionary dictionary];
                    drafts[kind] = value;
                    self.cfg.memberNoticeTemplates = drafts;
                    if ([self.cfg save]) return YES;
                    self.cfg.memberNoticeTemplates = previous;
                    return NO;
                };
                [self.navigationController pushViewController:editor animated:YES];
            });
        }]];
    }
    [picker addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    picker.popoverPresentationController.sourceView = self.tableView;
    picker.popoverPresentationController.sourceRect = self.tableView.bounds;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)editPurchaseNoticeInNavigation:(UINavigationController *)navigation {
    WXTextEditorVC *editor = [WXTextEditorVC new];
    editor.editorTitle = @"拿货通知";
    editor.initialText = [self.cfg purchaseNoticeTemplate];
    editor.tips = @"字段内容在预览中替换。可通过右上角调整显示顺序。";
    __weak WXTextEditorVC *weakEditor = editor;
    __weak typeof(self) weakSelf = self;
    editor.renderPreview = ^NSString *(NSString *text) { return [weakSelf.cfg previewPurchaseNoticeTemplate:text]; };
    editor.saveValidatedText = ^BOOL(NSString *value) {
        return [weakSelf.cfg savePurchaseNoticeTemplate:value];
    };
    UIAction *sort = [UIAction actionWithTitle:@"调整显示顺序" image:[UIImage systemImageNamed:@"arrow.up.arrow.down"]
        identifier:nil handler:^(UIAction *action) {
            WXTextEditorVC *current = weakEditor;
            WXSectionOrderVC *order = [[WXSectionOrderVC alloc] initWithStyle:UITableViewStyleInsetGrouped];
            order.orderTitle = @"拿货通知排序";
            order.order = [[current.textView.text componentsSeparatedByString:@"\n"] mutableCopy];
            order.onSave = ^(NSArray *lines) { weakEditor.textView.text = [lines componentsJoinedByString:@"\n"]; };
            [current.navigationController pushViewController:order animated:YES];
        }];
    UIAction *preview = [UIAction actionWithTitle:@"预览通知" image:[UIImage systemImageNamed:@"eye"]
        identifier:nil handler:^(UIAction *action) {
            WXTextEditorVC *current = weakEditor;
            WXTextEditorVC *preview = [WXTextEditorVC new];
            preview.editorTitle = @"当前采购通知";
            preview.initialText = [weakSelf.cfg previewPurchaseNoticeTemplate:current.textView.text];
            [preview loadViewIfNeeded];
            preview.textView.editable = NO;
            preview.navigationItem.rightBarButtonItem = nil;
            [current.navigationController pushViewController:preview animated:YES];
        }];
    editor.editorMenu = [UIMenu menuWithTitle:@"" children:@[preview, sort]];
    [navigation pushViewController:editor animated:YES];
}

- (void)editSalutationMode {
    [self.navigationController pushViewController:
        [[self class] editorForTitle:@"客户称呼方式" sections:@[@"客户通知"]] animated:YES];
}

- (void)editFallback {
    UIAlertController *ac = [WXMemberUI alertControllerWithTitle:@"识别失败回退称呼"
                                                                message:@"例如：老板 / 亲 / 您"
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) { tf.text = self.cfg.salutationFallback; }];
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSString *v = ac.textFields.firstObject.text;
        self.cfg.salutationFallback = v.length > 0 ? v : kWXDefaultSalutationFallback;
        [self.cfg save]; [self.tableView reloadData];
    }]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)editTemplate:(BOOL)isSub {
    NSString *title = isSub ? @"减分 / 调整通知模板" : @"加分 / 登记通知模板";
    NSString *current = isSub ? self.cfg.subNoticeTemplate : self.cfg.noticeTemplate;
    NSString *tips = @"可用占位符：{客户名} {本次米数} {本次积分} {当前积分} {累计米数} {等级} {等级福利} {排名行} {累计推荐人数} {升级提醒} {升级福利} {自定义内容} {备注}";
    // v0.14.0：分块模式优先渲染文案块，编辑整段模板原本"保存了却完全不生效"。
    // 现在保存即明确切到整段模板模式，并在提示里说清楚。
    tips = [tips stringByAppendingString:self.cfg.noticeUseBlocks
        ? @"\n\n当前是分块模式，保存后会自动切换为整段模板模式，这份模板才会生效。"
        : @"\n\n当前是整段模板模式，保存后立即生效。"];
    [self pushEditorWithTitle:title text:current tips:tips onSave:^(NSString *text) {
        if (text.length == 0) return;
        if (isSub) self.cfg.subNoticeTemplate = text; else self.cfg.noticeTemplate = text;
        self.cfg.noticeUseBlocks = NO;
        [self.cfg save];
        [self.tableView reloadData];
    }];
}

- (void)showRefreshedPurchaseNotice {
    NSString *template = [WXSettings refreshedPurchaseNoticeTemplate];
    NSString *text = [self.cfg previewPurchaseNoticeTemplate:template];
    UIAlertController *preview = [WXMemberUI alertControllerWithTitle:@"推荐采购模板预览"
        message:text preferredStyle:UIAlertControllerStyleAlert];
    [preview addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [preview addAction:[UIAlertAction actionWithTitle:@"确认替换当前采购通知" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        if ([self.cfg savePurchaseNoticeTemplate:template]) [self.tableView reloadData];
        else [self simpleAlert:@"采购通知模板保存失败。"];
    }]];
    [self presentViewController:preview animated:YES completion:nil];
}

- (void)previewTemplate {
    NSString *text = [self.cfg previewPurchaseNoticeTemplate:[self.cfg purchaseNoticeTemplate]];
    if (!text.length) text = [self.cfg previewNoticeText];
    UIAlertController *ac = [WXMemberUI alertControllerWithTitle:@"拿货通知预览"
                                                                message:text
                                                         preferredStyle:UIAlertControllerStyleAlert];
    if (![[self.cfg purchaseNoticeTemplate] isEqualToString:[WXSettings refreshedPurchaseNoticeTemplate]]) {
        [ac addAction:[UIAlertAction actionWithTitle:@"查看推荐模板" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            [self showRefreshedPurchaseNotice];
        }]];
    }
    [ac addAction:[UIAlertAction actionWithTitle:@"复制预览" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [UIPasteboard generalPasteboard].string = text ?: @"";
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)openTemplateLibrary {
    WXTemplateLibraryVC *lib = [WXTemplateLibraryVC new];
    __weak typeof(self) weakSelf = self;
    lib.openActiveNotice = ^(UINavigationController *navigation) { [weakSelf editPurchaseNoticeInNavigation:navigation]; };
    lib.onChanged = ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (self) [self.tableView reloadData];
    };
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:lib];
    nav.modalPresentationStyle = UIModalPresentationFullScreen;
    [self presentViewController:nav animated:YES completion:nil];
}

#pragma mark - 自定义展示区

- (void)editCustomBlockAtIndex:(NSUInteger)index {
    BOOL isNew = (index == NSNotFound);
    NSDictionary *b = isNew ? nil : self.cfg.customBlocks[index];

    UIAlertController *ac = [WXMemberUI alertControllerWithTitle:isNew ? @"添加自定义内容" : @"编辑自定义内容"
                                                                message:@"标题可留空；内容可以是一段文字，也可以直接放链接。用后台“排序”按钮调整上下顺序。"
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.text = b[@"title"]; tf.placeholder = @"标题（可留空）";
    }];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.text = b[@"content"]; tf.placeholder = @"内容或链接";
    }];
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    if (!isNew) {
        [ac addAction:[UIAlertAction actionWithTitle:@"删除" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
            NSMutableArray *arr = [self.cfg.customBlocks mutableCopy];
            [arr removeObjectAtIndex:index];
            self.cfg.customBlocks = arr; [self.cfg save]; [self.tableView reloadData];
        }]];
    }
    [ac addAction:[UIAlertAction actionWithTitle:@"保存并启用" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [self saveBlockAt:index ac:ac enabled:YES];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"保存但停用" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [self saveBlockAt:index ac:ac enabled:NO];
    }]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)saveBlockAt:(NSUInteger)index ac:(UIAlertController *)ac enabled:(BOOL)enabled {
    NSString *title = ac.textFields[0].text ?: @"";
    NSString *content = ac.textFields[1].text ?: @"";
    if (title.length == 0 && content.length == 0) return;
    NSDictionary *item = @{ @"title":title, @"content":content, @"enabled":@(enabled) };
    NSMutableArray *arr = [self.cfg.customBlocks mutableCopy];
    if (index == NSNotFound) [arr addObject:item];
    else [arr replaceObjectAtIndex:index withObject:item];
    self.cfg.customBlocks = arr;
    [self.cfg save];
    [self.tableView reloadData];
}

#pragma mark - 文本编辑

- (void)editTextFieldAtIndex:(NSInteger)row {
    NSArray *titles = @[@"指令前缀", @"增加积分词", @"减少积分词", @"查询指令", @"全部客户速览指令", @"设置面板指令", @"快捷备注标签"];
    NSArray *placeholders = @[@"#", @"加，增加，布料，米", @"减，扣除，退货", @"查，查询，查积分", @"导出，全部", @"设置", @"正常采购，补录，退货扣减"];
    NSString *current = @"";
    switch (row) {
        case 0: current = self.cfg.prefix; break;
        case 1: current = [self joinArray:self.cfg.addKeywords]; break;
        case 2: current = [self joinArray:self.cfg.subKeywords]; break;
        case 3: current = [self joinArray:self.cfg.queryCommands]; break;
        case 4: current = [self joinArray:self.cfg.exportCommands]; break;
        case 5: current = self.cfg.settingsCommand; break;
        case 6: current = [self joinArray:self.cfg.quickNotes]; break;
    }
    UIAlertController *ac = [WXMemberUI alertControllerWithTitle:titles[row]
                                                                message:row == 0 ? @"输入一个符号，例如 # 或 @。" : @"多个词用中文逗号或英文逗号分隔"
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.text = current; tf.placeholder = placeholders[row];
    }];
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSString *v = [ac.textFields.firstObject.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
        NSArray *list = [self splitWords:v];
        switch (row) {
            case 0: {
                NSMutableCharacterSet *symbols = [NSCharacterSet punctuationCharacterSet].mutableCopy;
                [symbols formUnionWithCharacterSet:NSCharacterSet.symbolCharacterSet];
                if (v.length != 1 || [v rangeOfCharacterFromSet:symbols].location == NSNotFound) {
                    [self simpleAlert:@"请填写一个符号，例如 # 或 @。"];
                    return;
                }
                NSString *previous = self.cfg.prefix;
                self.cfg.prefix = v;
                if (![self.cfg save]) { self.cfg.prefix = previous; [self simpleAlert:@"指令前缀未保存。"]; }
                [self.tableView reloadData];
                return;
            }
            case 3: {
                NSMutableArray *queries = [NSMutableArray arrayWithObject:@"查询"];
                for (NSString *query in list) {
                    if (WXRecognizesAccountingCommand([self.cfg fullCommand:query], self.cfg)) {
                        [self simpleAlert:@"查询关键词不能与记账指令冲突。"];
                        return;
                    }
                    if (![queries containsObject:query]) [queries addObject:query];
                }
                self.cfg.queryCommands = queries;
                break;
            }
            case 4: self.cfg.exportCommands = list; break;
            case 5: self.cfg.settingsCommand = v; break;
            case 6: self.cfg.quickNotes = list; break;
        }
        [self.cfg save]; [self.tableView reloadData];
    }]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (NSArray *)splitWords:(NSString *)s {
    NSArray *parts = [s componentsSeparatedByCharactersInSet:
                      [NSCharacterSet characterSetWithCharactersInString:@"，,、 "]];
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *p in parts) {
        NSString *t = [p stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if (t.length > 0) [out addObject:t];
    }
    return out;
}

- (void)editDuplicateWindow {
    UIAlertController *ac = [WXMemberUI alertControllerWithTitle:@"重复确认时间窗"
                                                                message:@"请输入整数"
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.keyboardType = UIKeyboardTypeNumberPad;
        tf.text = [NSString stringWithFormat:@"%ld", (long)self.cfg.duplicateWindowSeconds];
    }];
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSInteger v = [ac.textFields.firstObject.text integerValue];
        if (v < 1) v = 1;
        self.cfg.duplicateWindowSeconds = v;
        [self.cfg save]; [self.tableView reloadData];
    }]];
    [self presentViewController:ac animated:YES completion:nil];
}

#pragma mark - 等级编辑

/// 编辑会员专属链接文案（#会员 / 抽屉专链 / 客户详情发专链统一使用）
- (void)editMemberLinkTemplate {
    WXTextEditorVC *editor = [WXTextEditorVC new];
    editor.editorTitle = @"编辑会员专属链接文案";
    editor.initialText = self.cfg.memberLinkTemplate.length ? self.cfg.memberLinkTemplate : kWXDefaultMemberLinkTemplate;
    editor.footerTip = @"请保留 {专属短链}，发送时自动替换为客户专属链接";
    editor.resetButtonTitle = @"恢复默认文案";
    editor.onReset = ^NSString * {
        return kWXDefaultMemberLinkTemplate;
    };
    editor.renderPreview = ^NSString *(NSString *raw) {
        return [WXSettings renderMemberLinkTemplate:raw forLink:@"https://zyibo.cn/abU"];
    };
    editor.validateBeforeSave = ^NSString *(NSString *text) {
        NSString *trimmed = [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (!trimmed.length) return @"文案不能为空，请输入内容或点击「恢复默认文案」。";
        if ([trimmed rangeOfString:@"{专属短链}"].location == NSNotFound) {
            return @"请保留 {专属短链} 占位符，发送时将自动替换为客户专属链接。";
        }
        return nil;
    };
    __weak typeof(self) weakSelf = self;
    editor.saveValidatedText = ^BOOL(NSString *newText) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return NO;
        NSString *previous = self.cfg.memberLinkTemplate;
        self.cfg.memberLinkTemplate = newText;
        if (![self.cfg save]) {
            self.cfg.memberLinkTemplate = previous;
            return NO;
        }
        [self.tableView reloadData];
        return YES;
    };
    [self.navigationController pushViewController:editor animated:YES];
}

/// v0.9：编辑升级提醒 / 升级福利文案（客户通知里 {升级提醒}/{升级福利} 的内容）
- (void)editUpgradeTemplate:(BOOL)isBenefit {
    WXTextEditorVC *editor = [WXTextEditorVC new];
    editor.editorTitle = isBenefit ? @"升级福利文案" : @"升级提醒文案";
    editor.initialText = isBenefit
        ? (self.cfg.upgradeBenefitTemplate ?: kWXDefaultUpgradeBenefitTemplate)
        : (self.cfg.upgradeReminderTemplate ?: kWXDefaultUpgradeReminderTemplate);
    editor.tips = isBenefit
        ? @"{下一等级}会自动填入等级名称，{下一等级福利}会自动填入对应权益。需要换行时按回车。"
        : @"可用占位符：{差额米数} {下一等级} {当前等级} {当前米数}。\n例如：再买 {差额米数} 米就升{下一等级}啦~。留空恢复默认。";
    __weak typeof(self) weakSelf = self;
    editor.onSave = ^(NSString *newText) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        NSString *v = [newText stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (isBenefit) self.cfg.upgradeBenefitTemplate = v.length > 0 ? newText : kWXDefaultUpgradeBenefitTemplate;
        else           self.cfg.upgradeReminderTemplate = v.length > 0 ? newText : kWXDefaultUpgradeReminderTemplate;
        [self.cfg save];
        [self.tableView reloadData];
    };
    [self.navigationController pushViewController:editor animated:YES];
}

- (void)openLevelCustomers {
    WXLevelCustomersVC *groups = [[WXLevelCustomersVC alloc] initWithStyle:UITableViewStyleInsetGrouped];
    [self.navigationController pushViewController:groups animated:[UIView areAnimationsEnabled]];
}

- (void)editLevelAtIndex:(NSUInteger)index {
    BOOL isNew = index == NSNotFound;
    WXMemberLevelEditor *editor = [WXMemberLevelEditor new];
    NSArray *original = self.cfg.levels;
    editor.level = isNew ? nil : original[index];
    __weak typeof(self) weakSelf = self;
    editor.impactForLevel = ^NSString *(NSDictionary *level) {
        NSMutableArray *proposed = [original mutableCopy];
        if (isNew) [proposed addObject:level]; else proposed[index] = level;
        NSMutableSet *thresholds = [NSMutableSet set];
        for (NSDictionary *entry in proposed) {
            if ([thresholds containsObject:entry[@"min"]]) return nil;
            [thresholds addObject:entry[@"min"]];
        }
        if (![thresholds containsObject:@0]) return nil;
        WXPointsStore *store = [WXPointsStore sharedStore];
        NSUInteger upgrades = 0, downgrades = 0, renamed = 0;
        for (NSString *wxid in [store allWxidsSortedByPoints]) {
            NSInteger meters = [store metersForWxid:wxid];
            NSDictionary *before = [weakSelf.cfg levelForMeters:meters];
            NSDictionary *after = nil;
            for (NSDictionary *entry in proposed) {
                NSInteger min = [entry[@"min"] integerValue];
                if (min <= MAX(0, meters) && (!after || min > [after[@"min"] integerValue])) after = entry;
            }
            if ([after[@"min"] integerValue] > [before[@"min"] integerValue]) upgrades++;
            else if ([after[@"min"] integerValue] < [before[@"min"] integerValue]) downgrades++;
            else if (![after[@"name"] isEqual:before[@"name"]]) renamed++;
        }
        return [NSString stringWithFormat:@"预计 %lu 人升级，%lu 人降级，%lu 人的等级名称变更。保存后自动生效。",
            (unsigned long)upgrades, (unsigned long)downgrades, (unsigned long)renamed];
    };
    editor.saveLevel = ^BOOL(NSDictionary *level) {
        if (![weakSelf.cfg.levels isEqual:original]) return NO;
        NSMutableArray *updated = [original mutableCopy];
        if (isNew) [updated addObject:level];
        else {
            NSMutableDictionary *edited = [level mutableCopy];
            edited[@"monthlyBenefit"] = original[index][@"monthlyBenefit"] ?: @"";
            updated[index] = edited;
        }
        BOOL saved = [weakSelf.cfg saveMemberLevels:updated];
        if (saved) [weakSelf.tableView reloadData];
        return saved;
    };
    if (!isNew && [editor.level[@"min"] integerValue] != 0) {
        editor.deleteLevel = ^BOOL{
            NSMutableArray *updated = [original mutableCopy];
            [updated removeObjectAtIndex:index];
            BOOL saved = [weakSelf.cfg saveMemberLevels:updated];
            if (saved) [weakSelf.tableView reloadData];
            return saved;
        };
    }
    [self.navigationController pushViewController:editor animated:YES];
}

- (NSDictionary *)parseLevelsImportString:(NSString *)raw {
    NSString *trimmed = [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!trimmed.length) return nil;
    if ([trimmed hasPrefix:@"WXP-LEVELS-V1:"]) {
        trimmed = [[trimmed substringFromIndex:@"WXP-LEVELS-V1:".length]
            stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    }
    NSData *data = [trimmed dataUsingEncoding:NSUTF8StringEncoding];
    if (!data) return nil;
    id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if ([obj isKindOfClass:[NSArray class]]) {
        return @{ @"levels": obj };
    }
    if ([obj isKindOfClass:[NSDictionary class]] && [obj[@"levels"] isKindOfClass:[NSArray class]]) {
        return (NSDictionary *)obj;
    }
    return nil;
}

- (void)applyImportedLevelsPayload:(NSDictionary *)payload {
    NSArray *levels = [payload[@"levels"] isKindOfClass:[NSArray class]] ? payload[@"levels"] : nil;
    if (!levels.count || ![self.cfg saveMemberLevels:levels]) {
        [self simpleAlert:@"导入失败：等级数据无效（至少包含 1 个 0 米基础等级，名称不能为空，且各档米数不能重复）"];
        return;
    }
    BOOL templateUpdated = NO;
    if ([payload[@"upgradeReminderTemplate"] isKindOfClass:[NSString class]]) {
        self.cfg.upgradeReminderTemplate = payload[@"upgradeReminderTemplate"];
        templateUpdated = YES;
    }
    if ([payload[@"upgradeBenefitTemplate"] isKindOfClass:[NSString class]]) {
        self.cfg.upgradeBenefitTemplate = payload[@"upgradeBenefitTemplate"];
        templateUpdated = YES;
    }
    if (templateUpdated) [self.cfg save];
    [self.tableView reloadData];
    [self simpleAlert:[NSString stringWithFormat:@"已成功导入 %lu 个会员等级配置", (unsigned long)self.cfg.levels.count]];
}

- (void)exportLevelsConfig {
    NSMutableDictionary *payload = [NSMutableDictionary dictionary];
    payload[@"levels"] = self.cfg.levels ?: @[];
    payload[@"upgradeReminderTemplate"] = self.cfg.upgradeReminderTemplate ?: @"";
    payload[@"upgradeBenefitTemplate"] = self.cfg.upgradeBenefitTemplate ?: @"";
    NSError *err = nil;
    NSData *jsonData = [NSJSONSerialization dataWithJSONObject:payload options:0 error:&err];
    if (!jsonData) {
        [self simpleAlert:[NSString stringWithFormat:@"导出失败：%@", err.localizedDescription ?: @"序列化出错"]];
        return;
    }
    NSString *jsonStr = [[NSString alloc] initWithData:jsonData encoding:NSUTF8StringEncoding];
    NSString *exportStr = [@"WXP-LEVELS-V1:" stringByAppendingString:jsonStr ?: @""];
    [UIPasteboard generalPasteboard].string = exportStr;
    [self simpleAlert:[NSString stringWithFormat:@"已复制 %lu 个会员等级配置（含升级提醒与福利文案）。\n\n可发到微信或备忘录，在其他手机的「会员等级 -> 粘贴导入等级配置」一键覆盖导入。", (unsigned long)self.cfg.levels.count]];
}

- (void)importLevelsConfig {
    NSString *clip = [UIPasteboard generalPasteboard].string ?: @"";
    NSDictionary *parsed = [self parseLevelsImportString:clip];
    if (parsed) {
        NSArray *levels = parsed[@"levels"];
        NSMutableArray *names = [NSMutableArray array];
        for (id item in levels) {
            if ([item isKindOfClass:[NSDictionary class]]) {
                [names addObject:[NSString stringWithFormat:@"%@米·%@", item[@"min"] ?: @0, item[@"name"] ?: @"未命名"]];
            }
        }
        NSString *preview = [names componentsJoinedByString:@" → "];
        if (preview.length > 160) preview = [[preview substringToIndex:160] stringByAppendingString:@"..."];
        NSString *msg = [NSString stringWithFormat:@"检测到 %lu 个会员等级：\n%@\n\n导入后将覆盖本机当前的会员等级与升级文案，确定覆盖吗？",
            (unsigned long)levels.count, preview];
        UIAlertController *alert = [WXMemberUI alertControllerWithTitle:@"确认导入等级配置"
            message:msg preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        __weak typeof(self) weakSelf = self;
        [alert addAction:[UIAlertAction actionWithTitle:@"确认覆盖导入" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            [weakSelf applyImportedLevelsPayload:parsed];
        }]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }
    UIAlertController *prompt = [WXMemberUI alertControllerWithTitle:@"粘贴导入等级配置"
        message:@"剪贴板中未检测到有效的等级配置口令，请先在另一台手机点击「复制等级配置」，或直接粘贴到下方输入框："
        preferredStyle:UIAlertControllerStyleAlert];
    [prompt addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"粘贴 WXP-LEVELS-V1:... 口令";
        tf.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    [prompt addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    __weak typeof(self) weakSelf = self;
    [prompt addAction:[UIAlertAction actionWithTitle:@"导入" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSString *text = prompt.textFields.firstObject.text ?: @"";
        NSDictionary *manualParsed = [weakSelf parseLevelsImportString:text];
        if (!manualParsed) {
            [weakSelf simpleAlert:@"格式不正确，请确认完整复制了 WXP-LEVELS-V1: 开头的配置口令"];
            return;
        }
        [weakSelf applyImportedLevelsPayload:manualParsed];
    }]];
    [self presentViewController:prompt animated:YES completion:nil];
}
@end
