#import "ShackSilence.h"
#import <AVFAudio/AVFAudio.h>

static AVAudioEngine *g_engine;
static NSArray *g_observers;

void ShackSilenceStart(dispatch_queue_t queue, void (^said)(NSString *words)) {
    if (g_engine) return;
    AVAudioSession *session = AVAudioSession.sharedInstance;
    NSError *error = nil;
    BOOL ok = [session setCategory:AVAudioSessionCategoryPlayback mode:AVAudioSessionModeDefault
                           options:AVAudioSessionCategoryOptionMixWithOthers error:&error] && [session setActive:YES error:&error];
    AVAudioEngine *engine = g_engine = [AVAudioEngine new];
    AVAudioFormat *format = [engine.outputNode inputFormatForBus:0];
    AVAudioSourceNode *zeros = [[AVAudioSourceNode alloc] initWithFormat:format renderBlock:
        ^OSStatus(BOOL *isSilence, const AudioTimeStamp *time, AVAudioFrameCount frames, AudioBufferList *out) {
            for (UInt32 i = 0; i < out->mNumberBuffers; i++) memset(out->mBuffers[i].mData, 0, out->mBuffers[i].mDataByteSize);
            return noErr;   // isSilence stays NO: the output must really run
        }];
    [engine attachNode:zeros];
    [engine connect:zeros to:engine.mainMixerNode format:format];
    ok = ok && [engine startAndReturnError:&error];
    said(ok ? @"playing" : error.localizedDescription);

    void (^again)(NSNotification *) = ^(NSNotification *n) {
        if ([n.userInfo[AVAudioSessionInterruptionTypeKey] isEqual:@(AVAudioSessionInterruptionTypeBegan)]) return;
        dispatch_async(queue, ^{   // the engine's own queue must not wait for it
            if (g_engine != engine) return;
            NSError *error = nil;
            said([session setActive:YES error:&error] && [engine startAndReturnError:&error] ? @"playing" : error.localizedDescription);
        });
    };
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    g_observers = @[[center addObserverForName:AVAudioEngineConfigurationChangeNotification object:engine queue:nil usingBlock:again],
                    [center addObserverForName:AVAudioSessionInterruptionNotification object:nil queue:nil usingBlock:again]];
}

void ShackSilenceStop(void) {
    for (id observer in g_observers) [NSNotificationCenter.defaultCenter removeObserver:observer];
    g_observers = nil;
    [g_engine stop];
    g_engine = nil;
}
