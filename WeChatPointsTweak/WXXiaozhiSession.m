#import "WXXiaozhiSession.h"
#import <AVFoundation/AVFoundation.h>
#import <opus.h>

static NSInteger const WXInputRate = 16000;
static NSInteger const WXFrameSamples = 960; // 60 ms at 16 kHz, protocol v1
static NSUInteger const WXMaxReplyBytes = 48000 * 2 * 120;

NSArray<NSData *> *WXXiaozhiEncodePCM(NSData *pcm) {
    if (pcm.length < sizeof(opus_int16) || pcm.length > WXInputRate * 2 * 30) return nil;
    int error;
    OpusEncoder *encoder = opus_encoder_create((opus_int32)WXInputRate, 1, OPUS_APPLICATION_VOIP, &error);
    if (!encoder || error != OPUS_OK) {
        if (encoder) opus_encoder_destroy(encoder);
        return nil;
    }
    NSMutableArray *packets = [NSMutableArray array];
    const NSUInteger frameBytes = WXFrameSamples * sizeof(opus_int16);
    for (NSUInteger offset = 0; offset < pcm.length; offset += frameBytes) {
        opus_int16 samples[960] = {0};
        memcpy(samples, (const uint8_t *)pcm.bytes + offset, MIN(frameBytes, pcm.length - offset));
        unsigned char packet[1275];
        int bytes = opus_encode(encoder, samples, (int)WXFrameSamples, packet, sizeof(packet));
        if (bytes <= 0) { [packets removeAllObjects]; break; }
        [packets addObject:[NSData dataWithBytes:packet length:(NSUInteger)bytes]];
    }
    opus_encoder_destroy(encoder);
    return packets.count ? packets : nil;
}

static void WXAppend16(NSMutableData *data, uint16_t value) {
    uint16_t little = CFSwapInt16HostToLittle(value);
    [data appendBytes:&little length:2];
}
static void WXAppend32(NSMutableData *data, uint32_t value) {
    uint32_t little = CFSwapInt32HostToLittle(value);
    [data appendBytes:&little length:4];
}
NSData *WXXiaozhiWAV(NSData *pcm, uint32_t rate) {
    if (!pcm.length || pcm.length > WXMaxReplyBytes) return nil;
    NSMutableData *wav = [NSMutableData dataWithCapacity:44 + pcm.length];
    [wav appendBytes:"RIFF" length:4];
    WXAppend32(wav, (uint32_t)pcm.length + 36);
    [wav appendBytes:"WAVEfmt " length:8];
    WXAppend32(wav, 16);
    WXAppend16(wav, 1);
    WXAppend16(wav, 1);
    WXAppend32(wav, rate);
    WXAppend32(wav, rate * 2);
    WXAppend16(wav, 2);
    WXAppend16(wav, 16);
    [wav appendBytes:"data" length:4];
    WXAppend32(wav, (uint32_t)pcm.length);
    [wav appendData:pcm];
    return wav;
}

static NSArray *WXVoiceTools(void) {
    NSDictionary *empty = @{@"type": @"object", @"properties": @{}};
    return @[
        @{@"name": @"self.business.performance", @"description": @"读取真实账本的月目标、本周本月业绩与历史对比。", @"inputSchema": empty},
        @{@"name": @"self.business.customers", @"description": @"获取当前应该跟进、大客户维护、久未返单客户的本机候选。使用 returned ref 安排同一客户。", @"inputSchema": empty},
        @{@"name": @"self.assistant.preferences", @"description": @"读取用户要被怎样称呼以及助手名字。", @"inputSchema": empty},
        @{@"name": @"self.assistant.show_plan", @"description": @"把用户刚聊到的今日安排显示在卡片。最多三个短动作，暂存于当前页面。",
          @"inputSchema": @{@"type": @"object", @"properties": @{@"items": @{@"type": @"array", @"items": @{@"type": @"string"}}},
                            @"required": @[@"items"]}},
        @{@"name": @"self.business.propose_followup", @"description": @"提出跟进日期，手机上确认后才写入。date 为北京时间 yyyy-MM-dd。",
          @"inputSchema": @{@"type": @"object", @"properties": @{@"ref": @{@"type": @"string"}, @"date": @{@"type": @"string"}}, @"required": @[@"ref", @"date"]}}
    ];
}

@interface WXXiaozhiSession ()
@property (nonatomic, strong) NSURLSessionWebSocketTask *socket;
@property (nonatomic, copy) NSString *sessionID;
@property (nonatomic, strong) NSMutableData *reply;
@property (nonatomic) OpusDecoder *decoder;
@property (nonatomic) uint32_t outputRate;
@property (nonatomic) NSUInteger timeoutGeneration;
@property (nonatomic) BOOL awaitingTurn;
@property (nonatomic) BOOL toolsReady;
@end

@implementation WXXiaozhiSession

- (void)dealloc { [self close]; }

- (void)close {
    self.timeoutGeneration++;
    [self.socket cancelWithCloseCode:NSURLSessionWebSocketCloseCodeNormalClosure reason:nil];
    self.socket = nil;
    self.sessionID = nil;
    self.awaitingTurn = NO;
    self.toolsReady = NO;
    self.reply = nil;
    if (self.decoder) opus_decoder_destroy(self.decoder);
    self.decoder = NULL;
}

- (void)fail:(NSString *)message {
    [self close];
    if (self.onEvent) self.onEvent(@"error", message);
}

- (void)timeoutAfter:(NSTimeInterval)seconds message:(NSString *)message {
    NSUInteger generation = ++self.timeoutGeneration;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        typeof(self) self = weakSelf;
        if (self && self.timeoutGeneration == generation) [self fail:message];
    });
}

+ (NSDictionary<NSString *, NSString *> *)deviceIdentity {
    NSUserDefaults *store = NSUserDefaults.standardUserDefaults;
    NSString *client = [store stringForKey:@"WXP_XiaozhiClient"];
    if (![[NSUUID alloc] initWithUUIDString:client ?: @""]) {
        client = NSUUID.UUID.UUIDString.lowercaseString;
        [store setObject:client forKey:@"WXP_XiaozhiClient"];
    }
    NSString *idBody = [client stringByReplacingOccurrencesOfString:@"-" withString:@""];
    NSString *device = [NSString stringWithFormat:@"02:%@:%@:%@:%@:%@",
        [idBody substringWithRange:NSMakeRange(0, 2)], [idBody substringWithRange:NSMakeRange(2, 2)],
        [idBody substringWithRange:NSMakeRange(4, 2)], [idBody substringWithRange:NSMakeRange(6, 2)],
        [idBody substringWithRange:NSMakeRange(8, 2)]];
    return @{@"clientId": client, @"deviceId": device};
}

- (BOOL)connectTo:(NSURL *)url token:(NSString *)token {
    if (![url.scheme.lowercaseString isEqualToString:@"wss"] || !url.host.length ||
        url.user.length || url.password.length || !token.length ||
        [token rangeOfCharacterFromSet:NSCharacterSet.newlineCharacterSet].location != NSNotFound) return NO;
    [self close];
    NSDictionary *identity = WXXiaozhiSession.deviceIdentity;
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    [request setValue:[@"Bearer " stringByAppendingString:token] forHTTPHeaderField:@"Authorization"];
    [request setValue:@"1" forHTTPHeaderField:@"Protocol-Version"];
    [request setValue:identity[@"deviceId"] forHTTPHeaderField:@"Device-Id"];
    [request setValue:identity[@"clientId"] forHTTPHeaderField:@"Client-Id"];
    self.socket = [NSURLSession.sharedSession webSocketTaskWithRequest:request];
    [self.socket resume];
    [self receiveOn:self.socket];
    [self timeoutAfter:12 message:@"小智服务没有应答，请核对地址与令牌。"];
    [self sendJSON:@{@"type": @"hello", @"version": @1, @"transport": @"websocket",
        @"features": @{@"mcp": @YES},
        @"audio_params": @{@"format": @"opus", @"sample_rate": @16000, @"channels": @1, @"frame_duration": @60}}];
    return YES;
}

- (void)sendJSON:(NSDictionary *)json {
    NSData *data = [NSJSONSerialization dataWithJSONObject:json options:0 error:NULL];
    NSString *string = data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
    if (string) [self sendMessage:[[NSURLSessionWebSocketMessage alloc] initWithString:string]];
}

- (void)sendMessage:(NSURLSessionWebSocketMessage *)message {
    NSURLSessionWebSocketTask *socket = self.socket;
    __weak typeof(self) weakSelf = self;
    [socket sendMessage:message completionHandler:^(NSError *error) {
        if (error) dispatch_async(dispatch_get_main_queue(), ^{
            typeof(self) self = weakSelf;
            if (self && socket == self.socket) [self fail:@"与小智服务的连接断开了。"];
        });
    }];
}

- (void)receiveOn:(NSURLSessionWebSocketTask *)socket {
    __weak typeof(self) weakSelf = self;
    [socket receiveMessageWithCompletionHandler:^(NSURLSessionWebSocketMessage *message, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            typeof(self) self = weakSelf;
            if (!self || socket != self.socket) return;
            if (error || !message) { [self fail:@"小智服务已断开，可以重新连接。"]; return; }
            if (message.type == NSURLSessionWebSocketMessageTypeData) {
                [self appendAudio:message.data];
            } else if (message.string.length <= 65536) {
                id obj = [NSJSONSerialization JSONObjectWithData:[message.string dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL];
                if ([obj isKindOfClass:NSDictionary.class]) [self receiveJSON:obj];
            }
            if (socket == self.socket) [self receiveOn:socket];
        });
    }];
}

- (void)appendAudio:(NSData *)packet {
    if (!self.awaitingTurn || !self.decoder || !self.reply || !packet.length || packet.length > 4096) return;
    opus_int16 samples[5760];
    int count = opus_decode(self.decoder, packet.bytes, (opus_int32)packet.length, samples, 5760, 0);
    if (count <= 0) return;
    NSUInteger bytes = (NSUInteger)count * sizeof(opus_int16);
    if (self.reply.length + bytes > WXMaxReplyBytes) { [self fail:@"回复语音过长，请让小智分几句说。"]; return; }
    [self.reply appendBytes:samples length:bytes];
}

- (void)receiveJSON:(NSDictionary *)message {
    NSString *type = message[@"type"];
    if ([@"hello" isEqual:type] && !self.sessionID.length) {
        NSDictionary *audio = [message[@"audio_params"] isKindOfClass:NSDictionary.class] ? message[@"audio_params"] : @{};
        NSNumber *rate = [audio[@"sample_rate"] isKindOfClass:NSNumber.class] ? audio[@"sample_rate"] : @24000;
        if (![@[@8000, @12000, @16000, @24000, @48000] containsObject:rate] ||
            ![message[@"session_id"] isKindOfClass:NSString.class] || ![message[@"session_id"] length] ||
            (audio[@"format"] && ![@"opus" isEqual:audio[@"format"]]) ||
            (audio[@"channels"] && ![@1 isEqual:audio[@"channels"]])) {
            [self fail:@"小智服务的会话或音频格式不兼容。"];
            return;
        }
        int error;
        // Opus accepts any supported decoder rate. A stable 48 kHz output also handles
        // deployments whose hello echoes the input rate but whose TTS sends at 24 kHz.
        self.outputRate = 48000;
        self.decoder = opus_decoder_create((opus_int32)self.outputRate, 1, &error);
        if (!self.decoder || error != OPUS_OK) { [self fail:@"无法启动小智语音解码。"]; return; }
        self.sessionID = message[@"session_id"];
        [self timeoutAfter:10 message:@"语音已连接，但服务端未启用设备业务工具。"];
    } else if ([@"mcp" isEqual:type] && [message[@"payload"] isKindOfClass:NSDictionary.class]) {
        [self receiveToolRequest:message[@"payload"]];
    } else if (self.awaitingTurn && [@"stt" isEqual:type] && [message[@"text"] isKindOfClass:NSString.class]) {
        if (self.onEvent) self.onEvent(@"heard", message[@"text"]);
    } else if (self.awaitingTurn && [@"tts" isEqual:type]) {
        NSString *state = message[@"state"];
        if ([@"start" isEqual:state]) {
            self.reply = [NSMutableData data];
            opus_decoder_ctl(self.decoder, OPUS_RESET_STATE);
        } else if ([@"sentence_start" isEqual:state] && [message[@"text"] isKindOfClass:NSString.class]) {
            if (self.onEvent) self.onEvent(@"sentence", message[@"text"]);
        } else if ([@"stop" isEqual:state]) {
            NSData *wav = WXXiaozhiWAV(self.reply, self.outputRate);
            self.reply = nil;
            self.awaitingTurn = NO;
            self.timeoutGeneration++;
            if (self.onEvent) self.onEvent(@"reply", wav);
        }
    }
}

- (void)receiveToolRequest:(NSDictionary *)request {
    id identifier = request[@"id"];
    if (!identifier || !self.sessionID.length) return;
    id method = request[@"method"];
    NSDictionary *result;
    NSDictionary *error;
    if ([@"initialize" isEqual:method]) {
        NSDictionary *params = [request[@"params"] isKindOfClass:NSDictionary.class] ? request[@"params"] : @{};
        NSString *version = [params[@"protocolVersion"] isKindOfClass:NSString.class] ? params[@"protocolVersion"] : @"2024-11-05";
        result = @{@"protocolVersion": version, @"capabilities": @{@"tools": @{}},
                   @"serverInfo": @{@"name": @"WeChatMemberCenter", @"version": @"0.20.7"}};
    } else if ([@"tools/list" isEqual:method]) {
        result = @{@"tools": WXVoiceTools()};
    } else if ([@"tools/call" isEqual:method] && self.awaitingTurn) {
        NSDictionary *parameters = [request[@"params"] isKindOfClass:NSDictionary.class] ? request[@"params"] : @{};
        NSString *name = [parameters[@"name"] isKindOfClass:NSString.class] ? parameters[@"name"] : @"";
        NSDictionary *arguments = [parameters[@"arguments"] isKindOfClass:NSDictionary.class] ? parameters[@"arguments"] : @{};
        NSDictionary *value = self.runTool ? self.runTool(name, arguments) : nil;
        NSData *data = value ? [NSJSONSerialization dataWithJSONObject:value options:0 error:NULL] : nil;
        NSString *text = data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
        result = @{@"content": @[@{@"type": @"text", @"text": text ?: @"工具不可用"}], @"isError": @(!text)};
    } else {
        error = @{@"code": @(-32601), @"message": @"Method unavailable"};
    }
    NSMutableDictionary *payload = [@{@"jsonrpc": @"2.0", @"id": identifier} mutableCopy];
    if (result) payload[@"result"] = result;
    else payload[@"error"] = error;
    [self sendJSON:@{@"type": @"mcp", @"session_id": self.sessionID, @"payload": payload}];
    if ([@"tools/list" isEqual:method] && !self.toolsReady) {
        self.toolsReady = YES;
        self.timeoutGeneration++;
        if (self.onEvent) self.onEvent(@"ready", @"");
    }
}

- (BOOL)startTurn {
    if (!self.sessionID.length || !self.toolsReady || self.awaitingTurn) return NO;
    self.awaitingTurn = YES;
    [self timeoutAfter:90 message:@"这次回复等得有点久，请再试一次。"];
    return YES;
}

- (void)sendRecording:(NSURL *)file {
    AVAudioFile *audio = [[AVAudioFile alloc] initForReading:file commonFormat:AVAudioPCMFormatInt16
        interleaved:NO error:NULL];
    if (!audio || audio.processingFormat.sampleRate != WXInputRate || audio.processingFormat.channelCount != 1 ||
        audio.length < WXFrameSamples || audio.length > WXInputRate * 30) {
        if (self.onEvent) self.onEvent(@"input_error", @"录音太短或格式不符，请再说一次。");
        return;
    }
    AVAudioPCMBuffer *buffer = [[AVAudioPCMBuffer alloc] initWithPCMFormat:audio.processingFormat frameCapacity:(AVAudioFrameCount)audio.length];
    if (![audio readIntoBuffer:buffer error:NULL] || !buffer.int16ChannelData) {
        if (self.onEvent) self.onEvent(@"input_error", @"这段录音无法读取。");
        return;
    }
    NSArray<NSData *> *packets = WXXiaozhiEncodePCM([NSData dataWithBytes:buffer.int16ChannelData[0]
        length:(NSUInteger)buffer.frameLength * sizeof(int16_t)]);
    if (!packets.count || ![self startTurn]) {
        if (self.onEvent) self.onEvent(@"input_error", @"语音服务未就绪，请重连后再试。");
        return;
    }
    [self sendJSON:@{@"type": @"listen", @"session_id": self.sessionID, @"state": @"start", @"mode": @"manual"}];
    for (NSData *packet in packets) [self sendMessage:[[NSURLSessionWebSocketMessage alloc] initWithData:packet]];
    [self sendJSON:@{@"type": @"listen", @"session_id": self.sessionID, @"state": @"stop", @"mode": @"manual"}];
}

- (void)sendPrompt:(NSString *)text {
    if (!text.length || ![self startTurn]) return;
    [self sendJSON:@{@"type": @"listen", @"session_id": self.sessionID, @"state": @"detect", @"text": text}];
}
@end
