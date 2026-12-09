#import <AVFoundation/AVFoundation.h>
#import <UIKit/UIKit.h>

static NSString *const XZSampleURL = @"https://lf3-static.bytednsdoc.com/obj/eden-cn/lm_hz_ihsph/ljhwZthlaukjlkulzlp/portal/bigtts/%E6%B9%BE%E6%B9%BE%E5%B0%8F%E4%BD%95.mp3";

@interface XZNativePreviewVC : UIViewController <AVAudioRecorderDelegate, AVAudioPlayerDelegate>
@property (nonatomic, strong) UILabel *status;
@property (nonatomic, strong) UIButton *recordButton;
@property (nonatomic, strong) UIButton *replayButton;
@property (nonatomic, strong) UITextField *serviceField;
@property (nonatomic, strong) UITextField *tokenField;
@property (nonatomic, strong) AVAudioRecorder *recorder;
@property (nonatomic, strong) AVAudioPlayer *player;
@property (nonatomic, strong) NSURLSessionDataTask *request;
@property (nonatomic, strong) NSData *recordedAudio;
@property (nonatomic, copy) NSString *priorCategory;
@property (nonatomic, copy) NSString *priorMode;
@property (nonatomic) AVAudioSessionCategoryOptions priorOptions;
@property (nonatomic) BOOL visible;
@property (nonatomic) BOOL requestingPermission;
@property (nonatomic, copy) NSString *conversationID;
@end

@implementation XZNativePreviewVC

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"小智语音测试";
    self.view.backgroundColor = UIColor.systemGroupedBackgroundColor;

    UILabel *greeting = [UILabel new];
    greeting.text = @"小周，開工啦！";
    greeting.font = [UIFont preferredFontForTextStyle:UIFontTextStyleTitle1];
    greeting.adjustsFontForContentSizeCategory = YES;
    greeting.numberOfLines = 0;

    self.status = [UILabel new];
    self.status.text = @"先听湾湾小何，再试说一句。";
    self.status.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    self.status.adjustsFontForContentSizeCategory = YES;
    self.status.numberOfLines = 0;

    UIButton *sample = [self button:@"试听湾湾小何" action:@selector(playSample)];
    self.recordButton = [self button:@"点一下开始说话" action:@selector(recordTapped)];
    self.replayButton = [self button:@"回放刚才的录音" action:@selector(replayRecording)];
    self.replayButton.enabled = NO;

    UILabel *serviceLabel = [UILabel new];
    serviceLabel.text = @"语音服务（选填）";
    serviceLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    self.serviceField = [self field:@"HTTPS 语音接口地址"];
    self.serviceField.keyboardType = UIKeyboardTypeURL;
    self.tokenField = [self field:@"测试访问令牌"];
    self.tokenField.secureTextEntry = YES;
    [self.serviceField addTarget:self action:@selector(resetConversation) forControlEvents:UIControlEventEditingChanged];

    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[
        greeting, self.status, sample, self.recordButton, self.replayButton,
        serviceLabel, self.serviceField, self.tokenField
    ]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 14;
    stack.translatesAutoresizingMaskIntoConstraints = NO;

    UIScrollView *scroll = [UIScrollView new];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    [self.view addSubview:scroll];
    [scroll addSubview:stack];
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [scroll.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
        [scroll.topAnchor constraintEqualToAnchor:safe.topAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor],
        [stack.leadingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.leadingAnchor constant:20],
        [stack.trailingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.trailingAnchor constant:-20],
        [stack.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor constant:24],
        [stack.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor constant:-24],
        [stack.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor constant:-40]
    ]];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(interrupted:)
        name:AVAudioSessionInterruptionNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(backgrounded:)
        name:UIApplicationDidEnterBackgroundNotification object:nil];
    [self resetConversation];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (UIButton *)button:(NSString *)title action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    button.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
    button.layer.cornerRadius = 12;
    button.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    button.titleLabel.adjustsFontForContentSizeCategory = YES;
    [button setTitle:title forState:UIControlStateNormal];
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    [button.heightAnchor constraintGreaterThanOrEqualToConstant:48].active = YES;
    return button;
}

- (UITextField *)field:(NSString *)placeholder {
    UITextField *field = [UITextField new];
    field.borderStyle = UITextBorderStyleRoundedRect;
    field.placeholder = placeholder;
    field.accessibilityLabel = placeholder;
    field.autocapitalizationType = UITextAutocapitalizationTypeNone;
    field.autocorrectionType = UITextAutocorrectionTypeNo;
    [field.heightAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
    return field;
}

- (void)resetConversation {
    self.conversationID = NSUUID.UUID.UUIDString;
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    self.visible = YES;
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    self.visible = NO;
    [self cancelActivity];
    self.recordedAudio = nil;
    self.replayButton.enabled = NO;
    self.tokenField.text = @"";
    [self resetConversation];
}

- (void)backgrounded:(NSNotification *)note {
    if (self.visible) [self cancelActivity];
}

- (void)interrupted:(NSNotification *)note {
    if ([note.userInfo[AVAudioSessionInterruptionTypeKey] unsignedIntegerValue] != AVAudioSessionInterruptionTypeBegan) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!self.visible || (!self.recorder && !self.player)) return;
        [self cancelActivity];
        self.status.text = @"音频被系统打断了，可以再试一次。";
    });
}

- (void)cancelActivity {
    [self.request cancel];
    self.request = nil;
    NSURL *file = self.recorder.url;
    self.recorder.delegate = nil;
    [self.recorder stop];
    self.recorder = nil;
    if (file) [[NSFileManager defaultManager] removeItemAtURL:file error:nil];
    [self.player stop];
    self.player = nil;
    [self restoreAudioSession];
    [self.recordButton setTitle:@"点一下开始说话" forState:UIControlStateNormal];
    self.status.text = @"点麦克风开始说话。";
}

- (BOOL)activateAudioCategory:(NSString *)category options:(AVAudioSessionCategoryOptions)options {
    AVAudioSession *session = AVAudioSession.sharedInstance;
    self.priorCategory = session.category;
    self.priorMode = session.mode;
    self.priorOptions = session.categoryOptions;
    NSError *error = nil;
    if ([session setCategory:category mode:AVAudioSessionModeDefault options:options error:&error] &&
        [session setActive:YES error:&error]) return YES;
    [self restoreAudioSession];
    self.status.text = @"音频设备暂时不可用。";
    return NO;
}

- (void)restoreAudioSession {
    if (!self.priorCategory) return;
    AVAudioSession *session = AVAudioSession.sharedInstance;
    [session setActive:NO withOptions:AVAudioSessionSetActiveOptionNotifyOthersOnDeactivation error:nil];
    [session setCategory:self.priorCategory mode:self.priorMode options:self.priorOptions error:nil];
    self.priorCategory = nil;
}

- (void)recordTapped {
    [self.view endEditing:YES];
    if (self.recorder) {
        [self.recorder stop];
        return;
    }
    if (self.requestingPermission) return;
    [self cancelActivity];
    NSString *purpose = [NSBundle.mainBundle objectForInfoDictionaryKey:@"NSMicrophoneUsageDescription"];
    if (![purpose isKindOfClass:NSString.class] || purpose.length == 0) {
        self.status.text = @"当前微信安装包缺少麦克风权限声明，仍可以试听小智样音。";
        return;
    }
    self.requestingPermission = YES;
    [AVAudioSession.sharedInstance requestRecordPermission:^(BOOL granted) {
        dispatch_async(dispatch_get_main_queue(), ^{
            self.requestingPermission = NO;
            if (!self.visible || UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return;
            if (!granted) {
                self.status.text = @"请在 iPhone 的设置里允许微信访问麦克风。";
                return;
            }
            [self startRecording];
        });
    }];
}

- (void)startRecording {
    [self cancelActivity];
    if (![self activateAudioCategory:AVAudioSessionCategoryPlayAndRecord
                            options:AVAudioSessionCategoryOptionDefaultToSpeaker]) return;
    NSURL *file = [NSURL fileURLWithPath:[NSTemporaryDirectory()
        stringByAppendingPathComponent:[NSUUID.UUID.UUIDString stringByAppendingPathExtension:@"wav"]]];
    NSDictionary *settings = @{
        AVFormatIDKey: @(kAudioFormatLinearPCM), AVSampleRateKey: @16000,
        AVNumberOfChannelsKey: @1, AVLinearPCMBitDepthKey: @16
    };
    self.recorder = [[AVAudioRecorder alloc] initWithURL:file settings:settings error:nil];
    self.recorder.delegate = self;
    if (![self.recorder recordForDuration:30]) {
        [self cancelActivity];
        [[NSFileManager defaultManager] removeItemAtURL:file error:nil];
        self.status.text = @"没能开始录音，请再试一次。";
        return;
    }
    self.status.text = @"我在听。说完点一下结束。";
    [self.recordButton setTitle:@"说完了" forState:UIControlStateNormal];
}

- (void)audioRecorderDidFinishRecording:(AVAudioRecorder *)recorder successfully:(BOOL)flag {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (recorder != self.recorder) return;
        // Read the WAV after AVAudioRecorder has finished writing its header.
        NSData *audio = flag ? [NSData dataWithContentsOfURL:recorder.url] : nil;
        [self cancelActivity];
        if (audio.length < 3200) {
            self.status.text = @"这次录音太短，可以再说一次。";
            return;
        }
        self.recordedAudio = audio;
        self.replayButton.enabled = YES;
        [self sendRecording:audio];
    });
}

- (void)sendRecording:(NSData *)audio {
    NSString *address = [self.serviceField.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (address.length == 0) {
        self.status.text = @"录音成功。可以回放试听。连接语音服务后，小智会直接回复。";
        return;
    }
    NSURLComponents *components = [NSURLComponents componentsWithString:address];
    if (![components.scheme.lowercaseString isEqualToString:@"https"] || !components.host.length ||
        components.user.length || components.password.length) {
        self.status.text = @"请填写有效的 HTTPS 语音接口地址。";
        return;
    }
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:components.URL
        cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:30];
    request.HTTPMethod = @"POST";
    request.HTTPBody = audio;
    [request setValue:@"audio/wav" forHTTPHeaderField:@"Content-Type"];
    [request setValue:@"audio/mpeg, audio/wav" forHTTPHeaderField:@"Accept"];
    [request setValue:self.conversationID forHTTPHeaderField:@"X-Xiaozhi-Conversation"];
    if (self.tokenField.text.length) {
        [request setValue:[@"Bearer " stringByAppendingString:self.tokenField.text] forHTTPHeaderField:@"Authorization"];
    }
    [self loadAudio:request busy:@"小智想一下…" success:@"小智正在回复"];
}

- (void)playSample {
    [self cancelActivity];
    NSURLRequest *request = [NSURLRequest requestWithURL:[NSURL URLWithString:XZSampleURL]
        cachePolicy:NSURLRequestUseProtocolCachePolicy timeoutInterval:15];
    [self loadAudio:request busy:@"正在加载官方样音…" success:@"湾湾小何 · 官方样音"];
}

- (void)replayRecording {
    [self cancelActivity];
    if (self.recordedAudio.length) [self playData:self.recordedAudio status:@"正在回放你的录音"];
}

- (void)loadAudio:(NSURLRequest *)request busy:(NSString *)busy success:(NSString *)success {
    self.status.text = busy;
    __weak typeof(self) weakSelf = self;
    __block __weak NSURLSessionDataTask *activeRequest;
    NSURLSessionDataTask *task = [NSURLSession.sharedSession dataTaskWithRequest:request
        completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            typeof(self) self = weakSelf;
            NSURLSessionDataTask *active = activeRequest;
            if (!self || !active || self.request != active) return;
            self.request = nil;
            NSInteger code = [(NSHTTPURLResponse *)response statusCode];
            if (code == 401 || code == 403) {
                self.status.text = @"语音服务拒绝访问，请检查测试令牌。";
                return;
            }
            if (error || code < 200 || code >= 300 || !data.length || data.length > 5000000) {
                self.status.text = @"暂时没收到可播放的语音，请再试一次。";
                return;
            }
            [self playData:data status:success];
        });
    }];
    activeRequest = task;
    self.request = task;
    [task resume];
}

- (void)playData:(NSData *)audio status:(NSString *)status {
    if (![self activateAudioCategory:AVAudioSessionCategoryPlayback options:0]) return;
    self.player = [[AVAudioPlayer alloc] initWithData:audio error:nil];
    self.player.delegate = self;
    if (![self.player play]) {
        [self cancelActivity];
        self.status.text = @"这段语音无法播放。";
        return;
    }
    self.status.text = status;
}

- (void)audioPlayerDidFinishPlaying:(AVAudioPlayer *)player successfully:(BOOL)flag {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (player != self.player) return;
        [self cancelActivity];
        if (!flag) self.status.text = @"语音播放中断了。";
    });
}
@end

static void XZRegisterPreview(void) {
    static BOOL registered = NO;
    if (registered) return;
    Class managerClass = NSClassFromString(@"WCPluginsMgr");
    SEL shared = NSSelectorFromString(@"sharedInstance");
    if (![managerClass respondsToSelector:shared]) return;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
    id manager = [managerClass performSelector:shared];
#pragma clang diagnostic pop
    SEL registerSelector = NSSelectorFromString(@"registerControllerWithTitle:version:controller:");
    NSMethodSignature *signature = [manager methodSignatureForSelector:registerSelector];
    if (signature.numberOfArguments != 5) return;
    NSString *title = @"小智语音测试";
    NSString *version = @"v0.1.0";
    NSString *controller = NSStringFromClass(XZNativePreviewVC.class);
    @try {
        NSInvocation *call = [NSInvocation invocationWithMethodSignature:signature];
        call.selector = registerSelector;
        [call setArgument:&title atIndex:2];
        [call setArgument:&version atIndex:3];
        [call setArgument:&controller atIndex:4];
        [call invokeWithTarget:manager];
        registered = YES;
    } @catch (NSException *exception) {
        NSLog(@"[XiaozhiPreview] 无法注册测试入口：%@", exception.reason);
    }
}

__attribute__((constructor))
static void XZInstallPreview(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        XZRegisterPreview();
        for (NSNumber *delay in @[@1, @3, @8, @15]) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, delay.longLongValue * NSEC_PER_SEC),
                dispatch_get_main_queue(), ^{ XZRegisterPreview(); });
        }
        [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification
            object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
                XZRegisterPreview();
            }];
    });
}
