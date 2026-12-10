#import "WXXiaozhiCard.h"
#import "WXXiaozhiSession.h"
#import "WXOperatingPlan.h"
#import "WXPointsStore.h"
#import "../Repurchase/WXRepurchaseEngine.h"
#import "../Repurchase/WXRepurchaseBall.h"
#import <AVFoundation/AVFoundation.h>
#import <Security/Security.h>

static NSString *const WXAssistantKey = @"WXP_XiaozhiName";
static NSString *const WXAddressKey = @"WXP_XiaozhiAddress";
static NSString *const WXEndpointKey = @"WXP_XiaozhiEndpoint";
static NSString *const WXLastReminderKey = @"WXP_XiaozhiLastReminder";
static NSString *const WXRemindersKey = @"WXP_XiaozhiReminders";

typedef NS_ENUM(NSUInteger, WXXiaozhiActivity) {
    WXXiaozhiIdle, WXXiaozhiConnecting, WXXiaozhiRecording, WXXiaozhiWaiting, WXXiaozhiPlaying
};

static NSMutableDictionary *WXVoiceCredential(NSString *address) {
    return [@{(__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: @"WeChatMemberCenter.Xiaozhi", (__bridge id)kSecAttrAccount: address} mutableCopy];
}

static NSString *WXReadVoiceToken(NSString *address) {
    if (!address.length) return nil;
    NSMutableDictionary *query = WXVoiceCredential(address);
    query[(__bridge id)kSecReturnData] = @YES;
    CFTypeRef value = NULL;
    if (SecItemCopyMatching((__bridge CFDictionaryRef)query, &value) != errSecSuccess) return nil;
    NSData *data = CFBridgingRelease(value);
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
}

static BOOL WXSaveVoiceToken(NSString *address, NSString *token) {
    if (!address.length) return YES;
    NSMutableDictionary *query = WXVoiceCredential(address);
    if (!token.length) {
        OSStatus status = SecItemDelete((__bridge CFDictionaryRef)query);
        return status == errSecSuccess || status == errSecItemNotFound;
    }
    NSData *data = [token dataUsingEncoding:NSUTF8StringEncoding];
    NSDictionary *update = @{(__bridge id)kSecValueData: data};
    OSStatus status = SecItemUpdate((__bridge CFDictionaryRef)query, (__bridge CFDictionaryRef)update);
    if (status == errSecItemNotFound) {
        [query addEntriesFromDictionary:update];
        query[(__bridge id)kSecAttrAccessible] = (__bridge id)kSecAttrAccessibleWhenUnlockedThisDeviceOnly;
        status = SecItemAdd((__bridge CFDictionaryRef)query, NULL);
    }
    return status == errSecSuccess;
}

#import <Speech/Speech.h>

@interface WXXiaozhiCard () <AVAudioRecorderDelegate, AVAudioPlayerDelegate>
@property (nonatomic, weak) UIViewController *presenter;
@property (nonatomic, strong) UILabel *headerName;
@property (nonatomic, strong) UILabel *status;
@property (nonatomic, strong) UILabel *replyLabel;
@property (nonatomic, strong) UILabel *heardLabel;
@property (nonatomic, strong) UILabel *planLabel;
@property (nonatomic, strong) UIButton *toggle;
@property (nonatomic, strong) UIButton *settingsButton;
@property (nonatomic, strong) UIButton *microphone;
@property (nonatomic, strong) UIButton *confirm;
@property (nonatomic, strong) UIStackView *body;
@property (nonatomic, strong) WXXiaozhiSession *session;
@property (nonatomic, strong) AVAudioRecorder *recorder;
@property (nonatomic, strong) NSTimer *silenceTimer;
@property (nonatomic) BOOL continuousConversation;
@property (nonatomic) NSTimeInterval lastVoiceAt;
@property (nonatomic) NSTimeInterval listenStartedAt;
@property (nonatomic, strong) AVAudioEngine *wakeEngine;
@property (nonatomic, strong) SFSpeechRecognitionTask *wakeTask;
@property (nonatomic, strong) SFSpeechRecognizer *wakeRecognizer;
@property (nonatomic, strong) UIButton *wakeButton;
@property (nonatomic, strong) AVAudioPlayer *player;
@property (nonatomic, strong) NSMutableString *reply;
@property (nonatomic, copy) NSDictionary<NSString *, WXRepCustomer *> *candidates;
@property (nonatomic, strong) WXRepCustomer *pendingCustomer;
@property (nonatomic, strong) NSDate *pendingDate;
@property (nonatomic, copy) NSString *token;
@property (nonatomic, copy) NSString *priorAudioCategory;
@property (nonatomic, copy) NSString *priorAudioMode;
@property (nonatomic) AVAudioSessionCategoryOptions priorAudioOptions;
@property (nonatomic) WXXiaozhiActivity activity;
@property (nonatomic) BOOL connected;
@property (nonatomic) BOOL activeOnWorkbench;
@property (nonatomic) BOOL editingSettings;
@property (nonatomic) BOOL pendingPermission;
@property (nonatomic) BOOL remindAfterConnect;
@property (nonatomic) BOOL speakingReminder;
@property (nonatomic) BOOL recordAfterConnect;
@property (nonatomic) NSUInteger collapseGeneration;
@end

@implementation WXXiaozhiCard

- (instancetype)initWithPresenter:(UIViewController *)presenter {
    self = [super initWithFrame:CGRectZero];
    if (!self) return nil;
    _presenter = presenter;
    self.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
    self.layer.cornerRadius = 19;
    self.accessibilityIdentifier = @"xiaozhi.card";

    UIColor *accent = [UIColor colorWithRed:0.14 green:0.52 blue:0.39 alpha:1];
    UIImageView *icon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"waveform"]];
    icon.tintColor = accent;
    icon.contentMode = UIViewContentModeCenter;
    icon.backgroundColor = [accent colorWithAlphaComponent:0.13];
    icon.layer.cornerRadius = 10;
    [icon.widthAnchor constraintEqualToConstant:34].active = YES;
    [icon.heightAnchor constraintEqualToConstant:34].active = YES;
    self.headerName = [self label:UIFontTextStyleHeadline color:UIColor.labelColor];
    self.headerName.text = [self assistantName];
    self.headerName.accessibilityTraits = UIAccessibilityTraitHeader;
    [self.headerName setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    self.toggle = [self button:@"展开" image:@"chevron.down" action:@selector(toggleTapped)];
    self.toggle.accessibilityIdentifier = @"xiaozhi.toggle";
    self.settingsButton = [self button:@"" image:@"gearshape" action:@selector(openSettings)];
    self.settingsButton.accessibilityLabel = @"小智设置";
    self.settingsButton.hidden = YES;
    NSLayoutConstraint *settingsWidth = [self.settingsButton.widthAnchor constraintEqualToConstant:44];
    settingsWidth.priority = UILayoutPriorityRequired - 1;
    settingsWidth.active = YES;
    [self.toggle setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [self.toggle setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    UIStackView *top = [[UIStackView alloc] initWithArrangedSubviews:@[icon, self.headerName, self.settingsButton, self.toggle]];
    top.spacing = 8;
    top.alignment = UIStackViewAlignmentCenter;

    self.status = [self label:UIFontTextStyleCaption1 color:UIColor.secondaryLabelColor];
    self.heardLabel = [self label:UIFontTextStyleSubheadline color:UIColor.secondaryLabelColor];
    self.heardLabel.hidden = YES;
    self.replyLabel = [self label:UIFontTextStyleBody color:UIColor.labelColor];
    self.replyLabel.accessibilityIdentifier = @"xiaozhi.reply";
    self.replyLabel.text = @"想聊会儿，还是一起看看手头的事？";
    self.planLabel = [self label:UIFontTextStyleSubheadline color:UIColor.labelColor];
    self.planLabel.hidden = YES;
    NSLayoutConstraint *shortReply = [self.replyLabel.heightAnchor constraintGreaterThanOrEqualToConstant:42];
    shortReply.priority = UILayoutPriorityDefaultHigh;
    shortReply.active = YES;
    self.microphone = [self button:@"说话" image:@"mic.fill" action:@selector(micTapped)];
    self.microphone.tintColor = UIColor.whiteColor;
    self.microphone.backgroundColor = [UIColor colorWithRed:0.08 green:0.36 blue:0.27 alpha:1];
    self.microphone.layer.cornerRadius = 11;
    self.microphone.contentEdgeInsets = UIEdgeInsetsMake(6, 13, 6, 13);
    self.wakeButton = [self button:@"语音唤醒" image:@"waveform" action:@selector(wakeTapped)];
    [self.wakeButton setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    self.wakeButton.contentEdgeInsets = UIEdgeInsetsMake(4, 8, 4, 0);
    UIStackView *bottom = [[UIStackView alloc] initWithArrangedSubviews:@[self.microphone, self.wakeButton]];
    bottom.spacing = 10;
    bottom.alignment = UIStackViewAlignmentFill;
    self.confirm = [self button:@"查看待确认安排" image:@"calendar" action:@selector(confirmSchedule)];
    self.confirm.hidden = YES;
    self.body = [[UIStackView alloc] initWithArrangedSubviews:@[self.status, self.heardLabel, self.replyLabel,
        self.planLabel, self.confirm, bottom]];
    self.body.axis = UILayoutConstraintAxisVertical;
    self.body.spacing = 8;
    self.body.hidden = YES;
    self.body.accessibilityIdentifier = @"xiaozhi.body";
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[top, self.body]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 10;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:16],
        [stack.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-16],
        [stack.topAnchor constraintEqualToAnchor:self.topAnchor constant:9],
        [stack.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-9]
    ]];
    self.session = [WXXiaozhiSession new];
    __weak typeof(self) weakSelf = self;
    self.session.onEvent = ^(NSString *event, id value) { [weakSelf voiceEvent:event value:value]; };
    self.session.runTool = ^NSDictionary *(NSString *name, NSDictionary *args) { return [weakSelf toolNamed:name arguments:args]; };
    self.token = WXReadVoiceToken([NSUserDefaults.standardUserDefaults stringForKey:WXEndpointKey]);
    self.status.text = self.token.length ? @"点说话即可连接" : @"语音服务待配置";
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(audioInterrupted:)
        name:AVAudioSessionInterruptionNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(voiceAppInactive)
        name:UIApplicationWillResignActiveNotification object:nil];
    return self;
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [self stopAudio];
    [self.session close];
}

- (void)audioInterrupted:(NSNotification *)notification {
    if ([notification.userInfo[AVAudioSessionInterruptionTypeKey] unsignedIntegerValue] != AVAudioSessionInterruptionTypeBegan) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!self.recorder && !self.player && !self.wakeEngine) return;
        [self cancelVoiceActivity];
        [self setActivity:WXXiaozhiIdle status:@"语音被系统打断了，可以继续聊。"];
    });
}

- (void)voiceAppInactive {
    if (self.wakeEngine || self.continuousConversation) [self cancelVoiceActivity];
}

- (UILabel *)label:(UIFontTextStyle)style color:(UIColor *)color {
    UILabel *label = [UILabel new];
    label.font = [UIFont preferredFontForTextStyle:style];
    label.adjustsFontForContentSizeCategory = YES;
    label.numberOfLines = 0;
    label.textColor = color;
    [label setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisVertical];
    return label;
}

- (UIButton *)button:(NSString *)text image:(NSString *)image action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    [button setTitle:text forState:UIControlStateNormal];
    [button setImage:[UIImage systemImageNamed:image] forState:UIControlStateNormal];
    button.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
    button.titleLabel.adjustsFontForContentSizeCategory = YES;
    button.tintColor = [UIColor colorWithRed:0.14 green:0.52 blue:0.39 alpha:1];
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    NSLayoutConstraint *touch = [button.heightAnchor constraintGreaterThanOrEqualToConstant:44];
    touch.priority = UILayoutPriorityDefaultHigh;
    touch.active = YES;
    return button;
}

- (NSString *)assistantName {
    NSString *name = [NSUserDefaults.standardUserDefaults stringForKey:WXAssistantKey];
    return name.length ? name : @"小智";
}

- (void)setExpanded:(BOOL)expanded {
    self.body.hidden = !expanded;
    self.settingsButton.hidden = !expanded;
    [self.toggle setTitle:expanded ? @"收起" : @"展开" forState:UIControlStateNormal];
    [self.toggle setImage:[UIImage systemImageNamed:expanded ? @"chevron.up" : @"chevron.down"] forState:UIControlStateNormal];
    self.toggle.accessibilityLabel = [NSString stringWithFormat:@"%@%@", expanded ? @"收起" : @"展开", [self assistantName]];
    [self armCollapse];
}

- (void)toggleTapped {
    if (!self.body.hidden && (self.activity != WXXiaozhiIdle || self.wakeEngine)) [self cancelVoiceActivity];
    [self setExpanded:self.body.hidden];
}

- (void)cancelVoiceActivity {
    self.continuousConversation = NO;
    BOOL waiting = self.activity == WXXiaozhiConnecting || self.activity == WXXiaozhiWaiting;
    [self stopAudio];
    if (waiting) {
        [self.session close];
        self.connected = NO;
        self.remindAfterConnect = NO;
        self.recordAfterConnect = NO;
        self.speakingReminder = NO;
    }
    [self setActivity:WXXiaozhiIdle status:waiting ? @"已取消这一轮，可以接着聊" : @"已停止语音"];
}

- (void)armCollapse {
    NSUInteger generation = ++self.collapseGeneration;
    if (self.body.hidden || !self.activeOnWorkbench || self.activity != WXXiaozhiIdle ||
        self.editingSettings || self.pendingPermission || self.pendingCustomer || self.wakeEngine || UIAccessibilityIsVoiceOverRunning()) return;
    NSTimeInterval seconds = MIN(65.0, MAX(25.0, 15.0 + self.replyLabel.text.length * 0.24));
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        typeof(self) self = weakSelf;
        if (self && self.collapseGeneration == generation) [self setExpanded:NO];
    });
}

- (void)setActiveOnWorkbench:(BOOL)active {
    _activeOnWorkbench = active;
    if (!active) {
        self.continuousConversation = NO;
        [self stopAudio];
        [self.session close];
        self.connected = NO;
        self.remindAfterConnect = NO;
        self.speakingReminder = NO;
        self.recordAfterConnect = NO;
        if (self.token.length) [self setActivity:WXXiaozhiIdle status:@"对话已暂停"];
    } else {
        [self armCollapse];
        [self remindIfDue];
    }
}

- (void)setActivity:(WXXiaozhiActivity)activity status:(NSString *)status {
    self.activity = activity;
    self.status.text = status;
    NSString *action = @"说话";
    if (activity == WXXiaozhiRecording) action = @"结束对话";
    if (activity == WXXiaozhiPlaying) action = @"停止";
    if (activity == WXXiaozhiConnecting || activity == WXXiaozhiWaiting) action = @"取消";
    [self.microphone setTitle:action forState:UIControlStateNormal];
    self.microphone.accessibilityLabel = action;
    [self armCollapse];
}

- (void)remindIfDue {
    NSUserDefaults *store = NSUserDefaults.standardUserDefaults;
    if (self.editingSettings || self.activity != WXXiaozhiIdle || !self.token.length ||
        ![store boolForKey:WXRemindersKey] || [[store stringForKey:WXLastReminderKey] isEqualToString:WXRepCommon.todayKey]) return;
    NSString *today = WXRepCommon.todayKey;
    BOOL due = NO;
    for (WXRepCustomer *customer in WXRepurchaseEngine.todayList) {
        if (customer.scheduledFollowUp && [[WXRepCommon dayKey:customer.scheduledFollowUp] compare:today] != NSOrderedDescending) {
            due = YES;
            break;
        }
    }
    NSDate *now = NSDate.date;
    NSCalendar *calendar = WXRepCommon.businessCalendar;
    NSDateComponents *date = [calendar components:(NSCalendarUnitDay | NSCalendarUnitWeekday) fromDate:now];
    WXOperatingPlan *plan = [[WXOperatingPlan alloc] initWithDefaults:store date:now];
    if (!due && !(plan.monthlyTarget > 0 && (date.day == 1 || date.weekday == 2))) return;
    self.remindAfterConnect = YES;
    [self setExpanded:YES];
    if (self.connected) [self speakReminder];
    else [self connect];
}

- (void)speakReminder {
    self.remindAfterConnect = NO;
    self.speakingReminder = YES;
    [self beginReply];
    [self.session sendPrompt:@"请主动简短说一件值得留意的事。先查到期客户和本周、本月业绩。优先提到期约定，其次用实际数据说说下一步。客户以本机建议中的序号称呼。"];
}

- (void)beginReply {
    self.reply = [NSMutableString string];
    [self setActivity:WXXiaozhiWaiting status:@"在想怎么回你…"];
}

- (void)connect {
    NSString *saved = [NSUserDefaults.standardUserDefaults stringForKey:WXEndpointKey];
    [self setActivity:WXXiaozhiConnecting status:@"正在连接小智服务…"];
    if (![self.session connectTo:[NSURL URLWithString:saved ?: @""] token:self.token ?: @""]) {
        self.remindAfterConnect = NO;
        self.recordAfterConnect = NO;
        [self setActivity:WXXiaozhiIdle status:@"请配置 wss 服务地址和访问令牌。"];
    }
}

- (void)micTapped {
    if (self.wakeEngine) [self stopAudio];
    if (self.activity == WXXiaozhiPlaying || self.activity == WXXiaozhiConnecting || self.activity == WXXiaozhiWaiting) {
        [self cancelVoiceActivity];
        return;
    }
    if (self.recorder) { [self cancelVoiceActivity]; return; }
    if (!self.token.length || ![NSUserDefaults.standardUserDefaults stringForKey:WXEndpointKey].length) {
        [self openSettings];
        return;
    }
    self.continuousConversation = YES;
    if (!self.connected) { self.recordAfterConnect = YES; [self connect]; return; }
    if (self.pendingPermission) return;
    NSString *reason = [NSBundle.mainBundle objectForInfoDictionaryKey:@"NSMicrophoneUsageDescription"];
    if (![reason isKindOfClass:NSString.class] || !reason.length) {
        [self setActivity:WXXiaozhiIdle status:@"这个微信安装包缺少麦克风权限声明。"];
        return;
    }
    self.pendingPermission = YES;
    [self armCollapse];
    __weak typeof(self) weakSelf = self;
    [AVAudioSession.sharedInstance requestRecordPermission:^(BOOL granted) {
        dispatch_async(dispatch_get_main_queue(), ^{
            typeof(self) self = weakSelf;
            if (!self) return;
            self.pendingPermission = NO;
            if (!self.activeOnWorkbench || self.body.hidden || !self.connected ||
                UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return;
            if (granted) {
                self.continuousConversation = YES;
                [self startRecorder];
            }
            else [self setActivity:WXXiaozhiIdle status:@"请在 iPhone 设置里允许微信使用麦克风。"];
        });
    }];
}

- (void)wakeTapped {
    if (self.wakeEngine) { [self cancelVoiceActivity]; return; }
    if (self.activity != WXXiaozhiIdle || self.pendingPermission) return;
    NSBundle *host = NSBundle.mainBundle;
    id speechReason = [host objectForInfoDictionaryKey:@"NSSpeechRecognitionUsageDescription"];
    id microphoneReason = [host objectForInfoDictionaryKey:@"NSMicrophoneUsageDescription"];
    if (![speechReason isKindOfClass:NSString.class] || ![speechReason length] ||
        ![microphoneReason isKindOfClass:NSString.class] || ![microphoneReason length]) {
        [self setActivity:WXXiaozhiIdle status:@"当前微信安装包缺少语音识别权限，请用麦克风按钮。"];
        return;
    }
    self.pendingPermission = YES;
    [self armCollapse];
    __weak typeof(self) weakSelf = self;
    [SFSpeechRecognizer requestAuthorization:^(SFSpeechRecognizerAuthorizationStatus authorization) {
        [AVAudioSession.sharedInstance requestRecordPermission:^(BOOL granted) {
            dispatch_async(dispatch_get_main_queue(), ^{
                typeof(self) self = weakSelf;
                if (!self) return;
                self.pendingPermission = NO;
                if (!self.activeOnWorkbench || self.body.hidden || self.activity != WXXiaozhiIdle ||
                    UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return;
                if (granted && authorization == SFSpeechRecognizerAuthorizationStatusAuthorized) [self startWakeListener];
                else [self setActivity:WXXiaozhiIdle status:@"请允许微信使用麦克风和语音识别。"];
            });
        }];
    }];
}

- (void)startWakeListener {
    self.wakeRecognizer = [[SFSpeechRecognizer alloc] initWithLocale:[NSLocale localeWithLocaleIdentifier:@"zh-CN"]];
    if (!self.wakeRecognizer.supportsOnDeviceRecognition || !self.wakeRecognizer.available ||
        ![self activateAudio:AVAudioSessionCategoryPlayAndRecord options:AVAudioSessionCategoryOptionDefaultToSpeaker]) {
        [self stopAudio];
        [self setActivity:WXXiaozhiIdle status:@"本机中文唤醒暂不可用，请用麦克风按钮。"];
        return;
    }
    SFSpeechAudioBufferRecognitionRequest *request = [SFSpeechAudioBufferRecognitionRequest new];
    request.requiresOnDeviceRecognition = YES;
    request.shouldReportPartialResults = YES;
    request.contextualStrings = @[@"小智"];
    AVAudioEngine *engine = [AVAudioEngine new];
    AVAudioInputNode *input = engine.inputNode;
    AVAudioFormat *format = [input outputFormatForBus:0];
    if (!format.sampleRate || !format.channelCount) {
        [self stopAudio];
        [self setActivity:WXXiaozhiIdle status:@"麦克风暂不可用。"];
        return;
    }
    self.wakeEngine = engine;
    [input installTapOnBus:0 bufferSize:1024 format:format block:^(AVAudioPCMBuffer *buffer, AVAudioTime *time) {
        [request appendAudioPCMBuffer:buffer];
    }];
    __weak typeof(self) weakSelf = self;
    __weak AVAudioEngine *weakEngine = engine;
    self.wakeTask = [self.wakeRecognizer recognitionTaskWithRequest:request resultHandler:^(SFSpeechRecognitionResult *result, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            typeof(self) self = weakSelf;
            if (!self.wakeEngine || self.wakeEngine != weakEngine) return;
            if ([result.bestTranscription.formattedString containsString:@"小智"]) {
                [self stopAudio];
                [self micTapped];
            } else if (error || result.isFinal) {
                [self stopAudio];
                [self setActivity:WXXiaozhiIdle status:@"语音唤醒已暂停，可以重新开启。"];
            }
        });
    }];
    if (![engine startAndReturnError:NULL]) {
        [self stopAudio];
        [self setActivity:WXXiaozhiIdle status:@"麦克风暂不可用。"];
        return;
    }
    [self.wakeButton setTitle:@"关闭唤醒" forState:UIControlStateNormal];
    [self setActivity:WXXiaozhiIdle status:@"等待唤醒 · 说「小智」"];
}

- (BOOL)activateAudio:(NSString *)category options:(AVAudioSessionCategoryOptions)options {
    AVAudioSession *audio = AVAudioSession.sharedInstance;
    self.priorAudioCategory = audio.category;
    self.priorAudioMode = audio.mode;
    self.priorAudioOptions = audio.categoryOptions;
    BOOL ok = [audio setCategory:category mode:AVAudioSessionModeDefault options:options error:NULL] &&
        [audio setActive:YES error:NULL];
    if (!ok) [self stopAudio];
    return ok;
}

- (void)stopAudio {
    if (self.wakeEngine) {
        [self.wakeEngine.inputNode removeTapOnBus:0];
        [self.wakeEngine stop];
        self.wakeEngine = nil;
    }
    [self.wakeTask cancel];
    self.wakeTask = nil;
    self.wakeRecognizer = nil;
    [self.wakeButton setTitle:@"语音唤醒" forState:UIControlStateNormal];
    [self.silenceTimer invalidate];
    self.silenceTimer = nil;
    NSURL *file = self.recorder.url;
    self.recorder.delegate = nil;
    [self.recorder stop];
    self.recorder = nil;
    if (file) [NSFileManager.defaultManager removeItemAtURL:file error:NULL];
    [self.player stop];
    self.player = nil;
    if (self.priorAudioCategory) {
        AVAudioSession *audio = AVAudioSession.sharedInstance;
        [audio setActive:NO withOptions:AVAudioSessionSetActiveOptionNotifyOthersOnDeactivation error:NULL];
        [audio setCategory:self.priorAudioCategory mode:self.priorAudioMode options:self.priorAudioOptions error:NULL];
        self.priorAudioCategory = nil;
    }
}

- (void)startRecorder {
    if (![self activateAudio:AVAudioSessionCategoryPlayAndRecord options:AVAudioSessionCategoryOptionDefaultToSpeaker]) {
        [self setActivity:WXXiaozhiIdle status:@"音频设备暂时不可用。"];
        return;
    }
    NSURL *file = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:
        [NSUUID.UUID.UUIDString stringByAppendingPathExtension:@"wav"]]];
    self.recorder = [[AVAudioRecorder alloc] initWithURL:file settings:@{
        AVFormatIDKey: @(kAudioFormatLinearPCM), AVSampleRateKey: @16000, AVNumberOfChannelsKey: @1,
        AVLinearPCMBitDepthKey: @16, AVLinearPCMIsFloatKey: @NO} error:NULL];
    self.recorder.delegate = self;
    self.recorder.meteringEnabled = YES;
    if (![self.recorder recordForDuration:30]) {
        [self stopAudio];
        [self setActivity:WXXiaozhiIdle status:@"录音没有启动，请再试一次。"];
        return;
    }
    self.listenStartedAt = NSProcessInfo.processInfo.systemUptime;
    self.lastVoiceAt = 0;
    __weak typeof(self) weakSelf = self;
    self.silenceTimer = [NSTimer scheduledTimerWithTimeInterval:0.12 repeats:YES block:^(NSTimer *timer) {
        [weakSelf checkForSilence];
    }];
    [self setActivity:WXXiaozhiRecording status:@"在听 · 停顿后自动发送"];
}

- (void)checkForSilence {
    if (!self.recorder.isRecording) return;
    [self.recorder updateMeters];
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    if ([self.recorder averagePowerForChannel:0] > -37.0f) self.lastVoiceAt = now;
    if (self.lastVoiceAt > 0 && now - self.lastVoiceAt >= 0.9) {
        [self.recorder stop];
    } else if (!self.lastVoiceAt && now - self.listenStartedAt >= 12) {
        [self cancelVoiceActivity];
        [self setActivity:WXXiaozhiIdle status:@"没听到声音，点麦克风继续聊。"];
    }
}

- (void)audioRecorderDidFinishRecording:(AVAudioRecorder *)recorder successfully:(BOOL)success {
    if (self.recorder != recorder) return;
    NSURL *file = recorder.url;
    self.recorder = nil;
    [self stopAudio];
    if (success) {
        [self beginReply];
        [self.session sendRecording:file];
    } else {
        [self setActivity:WXXiaozhiIdle status:@"录音已中断。"];
    }
    [NSFileManager.defaultManager removeItemAtURL:file error:NULL];
}

- (void)audioPlayerDidFinishPlaying:(AVAudioPlayer *)player successfully:(BOOL)flag {
    if (player != self.player) return;
    [self stopAudio];
    if (flag && self.continuousConversation && self.connected && self.activeOnWorkbench &&
        !self.body.hidden && !self.pendingCustomer && !self.presenter.presentedViewController &&
        UIApplication.sharedApplication.applicationState == UIApplicationStateActive) {
        [self startRecorder];
        return;
    }
    self.continuousConversation = NO;
    [self setActivity:WXXiaozhiIdle status:flag ? @"可以接着聊" : @"播放中断了"];
}

- (void)voiceEvent:(NSString *)event value:(id)value {
    if ([event isEqualToString:@"ready"]) {
        self.connected = YES;
        if (self.remindAfterConnect) [self speakReminder];
        else {
            [self setActivity:WXXiaozhiIdle status:@"已连接 · 点说话"];
            if (self.recordAfterConnect) {
                self.recordAfterConnect = NO;
                [self micTapped];
            }
        }
    } else if ([event isEqualToString:@"heard"]) {
        self.heardLabel.text = [@"你：" stringByAppendingString:value];
        self.heardLabel.hidden = NO;
    } else if ([event isEqualToString:@"sentence"]) {
        if (self.reply.length < 2500) [self.reply appendString:value];
        self.replyLabel.text = self.reply;
    } else if ([event isEqualToString:@"reply"]) {
        BOOL reminder = self.speakingReminder;
        self.speakingReminder = NO;
        if (!self.activeOnWorkbench || !value || ![self activateAudio:AVAudioSessionCategoryPlayback options:0]) {
            [self setActivity:WXXiaozhiIdle status:@"这次没有可播放的语音。"];
            return;
        }
        self.player = [[AVAudioPlayer alloc] initWithData:value error:NULL];
        self.player.delegate = self;
        if ([self.player play]) {
            if (reminder) [NSUserDefaults.standardUserDefaults setObject:WXRepCommon.todayKey forKey:WXLastReminderKey];
            [self setActivity:WXXiaozhiPlaying status:@"正在回复"];
        } else {
            [self stopAudio];
            [self setActivity:WXXiaozhiIdle status:@"语音播放失败。"];
        }
    } else {
        self.continuousConversation = NO;
        if ([event isEqualToString:@"error"]) {
            self.connected = NO;
            self.speakingReminder = NO;
            self.remindAfterConnect = NO;
            self.recordAfterConnect = NO;
        }
        [self stopAudio];
        [self setActivity:WXXiaozhiIdle status:value];
    }
}

- (void)openSettings {
    if (!self.presenter || self.presenter.presentedViewController || self.activity != WXXiaozhiIdle) return;
    self.editingSettings = YES;
    [self armCollapse];
    NSUserDefaults *store = NSUserDefaults.standardUserDefaults;
    WXOperatingPlan *plan = [[WXOperatingPlan alloc] initWithDefaults:store date:NSDate.date];
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"小智设置"
        message:@"按顺序设置助手名字、对你的称呼、本月米数目标和独立小智服务。称呼可留空。"
        preferredStyle:UIAlertControllerStyleAlert];
    NSArray *labels = @[@"助手名字", @"怎么称呼你", @"本月米数目标", @"wss:// 小智服务地址", @"服务访问令牌"];
    NSArray *values = @[[self assistantName], [store stringForKey:WXAddressKey] ?: @"",
        @(plan.monthlyTarget).stringValue, [store stringForKey:WXEndpointKey] ?: @"", @""];
    for (NSUInteger index = 0; index < labels.count; index++) {
        [sheet addTextFieldWithConfigurationHandler:^(UITextField *field) {
            field.placeholder = labels[index];
            field.accessibilityLabel = labels[index];
            field.text = values[index];
            if (index == 2) field.keyboardType = UIKeyboardTypeNumberPad;
            if (index >= 3) {
                field.autocapitalizationType = UITextAutocapitalizationTypeNone;
                field.autocorrectionType = UITextAutocorrectionTypeNo;
                field.keyboardType = UIKeyboardTypeURL;
            }
            field.secureTextEntry = index == 4;
            if (index == 4 && self.token.length) field.placeholder = @"已保存 · 留空沿用同地址令牌";
        }];
    }
    __weak typeof(self) weakSelf = self;
    __weak UIAlertController *weakSheet = sheet;
    NSString *switchLabel = [store boolForKey:WXRemindersKey] ? @"保存并关闭到期提醒" : @"保存并开启到期提醒";
    [sheet addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [weakSelf saveSettings:weakSheet.textFields plan:plan toggleReminder:NO];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:switchLabel style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [weakSelf saveSettings:weakSheet.textFields plan:plan toggleReminder:YES];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"复制设备编号" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSDictionary *identity = WXXiaozhiSession.deviceIdentity;
        UIPasteboard.generalPasteboard.string = [NSString stringWithFormat:@"Client-Id: %@\nDevice-Id: %@",
            identity[@"clientId"], identity[@"deviceId"]];
        weakSelf.editingSettings = NO;
        [weakSelf setActivity:WXXiaozhiIdle status:@"编号已复制，可用于签发服务令牌。"];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:^(UIAlertAction *action) {
        weakSelf.editingSettings = NO;
        [weakSelf armCollapse];
    }]];
    [self.presenter presentViewController:sheet animated:YES completion:nil];
}

- (void)saveSettings:(NSArray<UITextField *> *)fields plan:(WXOperatingPlan *)plan toggleReminder:(BOOL)toggleReminder {
    self.editingSettings = NO;
    if (fields.count != 5) return;
    NSString *target = fields[2].text ?: @"";
    NSCharacterSet *digits = [NSCharacterSet characterSetWithCharactersInString:@"0123456789"];
    NSString *address = [fields[3].text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSURL *url = [NSURL URLWithString:address ?: @""];
    if (target.length > 7 || [target rangeOfCharacterFromSet:digits.invertedSet].location != NSNotFound ||
        (address.length && (![url.scheme.lowercaseString isEqualToString:@"wss"] || !url.host.length || url.user.length || url.password.length))) {
        [self setActivity:WXXiaozhiIdle status:@"目标请填写整数，服务地址请以 wss:// 开头。"];
        return;
    }
    NSUserDefaults *store = NSUserDefaults.standardUserDefaults;
    NSString *previous = [store stringForKey:WXEndpointKey];
    NSString *token = [fields[4].text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!token.length && [previous isEqualToString:address]) token = self.token;
    BOOL savedToken = WXSaveVoiceToken(address, token);
    for (NSUInteger i = 0; i < 2; i++) {
        NSString *name = [fields[i].text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
        if (name.length > 24) name = [name substringWithRange:[name rangeOfComposedCharacterSequencesForRange:NSMakeRange(0, 24)]];
        [store setObject:name forKey:i == 0 ? WXAssistantKey : WXAddressKey];
    }
    [plan setMonthlyTarget:target.integerValue];
    [store setObject:address ?: @"" forKey:WXEndpointKey];
    if (toggleReminder) [store setBool:![store boolForKey:WXRemindersKey] forKey:WXRemindersKey];
    self.headerName.text = [self assistantName];
    self.token = address.length ? token : nil;
    [self.session close];
    self.connected = NO;
    [self setActivity:WXXiaozhiIdle status:!savedToken ? @"令牌只在本次会话有效" :
        (self.token.length && address.length ? @"已保存 · 点说话即可连接" : @"语音服务待配置")];
}

- (NSDictionary *)toolNamed:(NSString *)name arguments:(NSDictionary *)arguments {
    if ([name isEqualToString:@"self.assistant.preferences"]) {
        return @{@"assistantName": [self assistantName], @"addressUserAs": [NSUserDefaults.standardUserDefaults stringForKey:WXAddressKey] ?: @""};
    }
    if ([name isEqualToString:@"self.business.performance"]) {
        NSDate *now = NSDate.date;
        WXPointsStore *store = WXPointsStore.sharedStore;
        WXOperatingPlan *plan = [[WXOperatingPlan alloc] initWithDefaults:NSUserDefaults.standardUserDefaults date:now];
        return @{@"scope": @"本机可读真实流水（含已同步）；hasArchivedRecords 为真表示可能有旧归档缺口",
                 @"monthTargetMeters": @(plan.monthlyTarget), @"week": [store performanceReviewForPeriod:@"week" date:now],
                 @"month": [store performanceReviewForPeriod:@"month" date:now]};
    }
    if ([name isEqualToString:@"self.business.customers"]) {
        NSMutableDictionary *mapping = [NSMutableDictionary dictionary];
        NSMutableArray *rows = [NSMutableArray array];
        for (WXRepCustomer *customer in WXRepurchaseEngine.todayList) {
            if (rows.count >= 12) break;
            if (!customer.wxid.length || [WXRepCommon isMutedForWxid:customer.wxid]) continue;
            NSString *reference = NSUUID.UUID.UUIDString;
            mapping[reference] = customer;
            NSString *scheduled = customer.scheduledFollowUp ? [WXRepCommon dayKey:customer.scheduledFollowUp] : @"";
            [rows addObject:@{@"ref": reference, @"order": @(rows.count + 1), @"status": [WXRepCommon stateTitle:customer.state],
                @"daysSincePurchase": @(customer.daysSince), @"typicalCycleDays": @(customer.cycleTrusted ? customer.avgCycleDays : 0),
                @"priorityCustomer": @([customer.valueTier isEqualToString:@"高价值"]),
                @"scheduledDay": scheduled}];
        }
        self.candidates = mapping;
        return @{@"today": WXRepCommon.todayKey, @"customers": rows};
    }
    if ([name isEqualToString:@"self.business.propose_followup"]) {
        NSString *ref = [arguments[@"ref"] isKindOfClass:NSString.class] ? arguments[@"ref"] : @"";
        NSString *desired = [arguments[@"date"] isKindOfClass:NSString.class] ? arguments[@"date"] : @"";
        NSString *key = [desired stringByReplacingOccurrencesOfString:@"-" withString:@""];
        NSDate *date = [WXRepCommon dateFromDayKey:key];
        WXRepCustomer *customer = self.candidates[ref];
        if (!customer || !date || ![[WXRepCommon dayKey:date] isEqualToString:key] ||
            [key compare:WXRepCommon.todayKey] != NSOrderedDescending || self.pendingCustomer) {
            return @{@"state": @"rejected", @"reason": @"请选择当前名单中的一位客户和未来日期。请先确认已有提议。"};
        }
        self.pendingCustomer = customer;
        self.pendingDate = date;
        [self.confirm setTitle:[NSString stringWithFormat:@"确认跟进 · %@", customer.name ?: @"客户"] forState:UIControlStateNormal];
        self.confirm.hidden = NO;
        [self setExpanded:YES];
        return @{@"state": @"awaiting_local_confirmation", @"scheduledDay": key};
    }
    if ([name isEqualToString:@"self.assistant.show_plan"]) {
        NSArray *items = [arguments[@"items"] isKindOfClass:NSArray.class] ? arguments[@"items"] : @[];
        NSMutableArray *lines = [NSMutableArray array];
        for (id item in items) {
            if (![item isKindOfClass:NSString.class] || ![item length] || [item length] > 100) continue;
            [lines addObject:[@"· " stringByAppendingString:item]];
            if (lines.count == 3) break;
        }
        self.planLabel.text = [lines componentsJoinedByString:@"\n"];
        self.planLabel.hidden = !lines.count;
        if (lines.count) [self setExpanded:YES];
        return @{@"state": @"shown", @"items": @(lines.count)};
    }
    return nil;
}

- (void)confirmSchedule {
    if (!self.presenter) return;
    if (!self.pendingCustomer || self.presenter.presentedViewController || self.activity != WXXiaozhiIdle) return;
    WXRepCustomer *customer = self.pendingCustomer;
    NSDate *date = self.pendingDate;
    UIAlertController *confirm = [UIAlertController alertControllerWithTitle:@"确认跟进日期"
        message:[NSString stringWithFormat:@"%@ · %@", customer.name ?: @"客户", [WXRepCommon shortDate:date]]
        preferredStyle:UIAlertControllerStyleAlert];
    __weak typeof(self) weakSelf = self;
    [confirm addAction:[UIAlertAction actionWithTitle:@"保存安排" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        WXRepCustomer *current = [WXRepurchaseEngine customerForWxid:customer.wxid];
        if (!current || [WXRepCommon isMutedForWxid:customer.wxid]) {
            [weakSelf finishSchedule:@"客户记录已变动，请刷新后重新安排"];
            return;
        }
        BOOL saved = [WXRepCommon scheduleFollowUpForWxid:current.wxid on:date];
        if (saved) [NSNotificationCenter.defaultCenter postNotificationName:WXRepFollowChangedNotification object:nil];
        [weakSelf finishSchedule:saved ? @"已记到跟进安排" : @"日期无效或保存失败"];
    }]];
    [confirm addAction:[UIAlertAction actionWithTitle:@"取消这项安排" style:UIAlertActionStyleCancel handler:^(UIAlertAction *action) {
        [weakSelf finishSchedule:@"已取消这项安排"];
    }]];
    [self.presenter presentViewController:confirm animated:YES completion:nil];
}

- (void)finishSchedule:(NSString *)text {
    self.pendingCustomer = nil;
    self.pendingDate = nil;
    self.confirm.hidden = YES;
    [self setActivity:WXXiaozhiIdle status:text];
}

@end
