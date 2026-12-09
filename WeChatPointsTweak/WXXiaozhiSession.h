#import <Foundation/Foundation.h>

typedef NSDictionary * (^WXXiaozhiToolHandler)(NSString *name, NSDictionary *arguments);
typedef void (^WXXiaozhiEventHandler)(NSString *event, id value);

@interface WXXiaozhiSession : NSObject
@property (nonatomic, copy) WXXiaozhiEventHandler onEvent;
@property (nonatomic, copy) WXXiaozhiToolHandler runTool;
+ (NSDictionary<NSString *, NSString *> *)deviceIdentity;
- (BOOL)connectTo:(NSURL *)url token:(NSString *)token;
- (void)close;
- (void)sendRecording:(NSURL *)file;
- (void)sendPrompt:(NSString *)text;
@end

/// Pure codec helpers used by the voice session and the simulator check.
NSArray<NSData *> *WXXiaozhiEncodePCM(NSData *pcm);
NSData *WXXiaozhiWAV(NSData *pcm, uint32_t sampleRate);
