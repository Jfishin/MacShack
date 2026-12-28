#import "PlaySound.h"
#import <AVFAudio/AVFAudio.h>
#import <dlfcn.h>
#import <pthread.h>

static pthread_mutex_t g_lock = PTHREAD_MUTEX_INITIALIZER;
static AudioUnit g_unit;   // the engine's, while it plays
static NSTimeInterval g_buffer;   // what it asked iOS for: a low-latency game goes silent with a bigger one

OSStatus PlaySoundUnitStart(AudioUnit unit) {
    pthread_mutex_lock(&g_lock);
    OSStatus s = AudioOutputUnitStart(unit);
    if (!s) { g_unit = unit; g_buffer = AVAudioSession.sharedInstance.preferredIOBufferDuration; }
    pthread_mutex_unlock(&g_lock);
    return s;
}
OSStatus PlaySoundUnitStop(AudioUnit unit) {
    pthread_mutex_lock(&g_lock);
    if (g_unit == unit) g_unit = NULL;
    OSStatus s = AudioOutputUnitStop(unit);
    pthread_mutex_unlock(&g_lock);
    return s;
}

static NSString *startAgain(void) {
    NSMutableArray<NSString *> *said = [NSMutableArray array];
    NSError *error = nil;
    if (![AVAudioSession.sharedInstance setActive:YES error:&error]) [said addObject:[@"session: " stringByAppendingString:error.localizedDescription]];
    pthread_mutex_lock(&g_lock);
    if (g_unit) {   // initialized anew: for the new output's own format
        AudioOutputUnitStop(g_unit);
        AudioUnitUninitialize(g_unit);
        if (g_buffer > 0) [AVAudioSession.sharedInstance setPreferredIOBufferDuration:g_buffer error:nil];   // lost when a monitor goes
        OSStatus s = AudioUnitInitialize(g_unit) ?: AudioOutputUnitStart(g_unit);
        [said addObject:s ? [NSString stringWithFormat:@"the engine's sound FAILED (%d)", (int)s] : @"the engine's sound started again"];
    }
    pthread_mutex_unlock(&g_lock);
    NSString *(*mac)(void) = (NSString *(*)(void))dlsym(RTLD_DEFAULT, "ShackAudioStartAgain");   // libShackAudioToolbox, in a Mac game's run
    if (mac) [said addObject:mac()];
    return said.count ? [said componentsJoinedByString:@", "] : @"nothing plays";
}

static NSString *output(AVAudioSessionRouteDescription *route) {
    NSString *names = [[route.outputs valueForKey:@"portType"] componentsJoinedByString:@"+"];   // not portName: AirPods carry their owner's name
    return names.length ? names : @"none";
}

void PlaySoundFollow(void (^note)(NSString *line)) {
    AVAudioSession *session = AVAudioSession.sharedInstance;
    // Without it iOS interrupts a session that does not mix (a Mac game's, shims/AudioToolbox) when its output is unplugged.
    [session setPrefersInterruptionOnRouteDisconnect:NO error:nil];
    void (^again)(NSString *) = ^(NSString *why) {
        // Half a second later: the new output is up by then.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            NSString *did = startAgain();
            note([NSString stringWithFormat:@"sound: %@; now %@, %.0f Hz in %.0f ms pieces, volume %.0f%%: %@", why,
                  output(session.currentRoute), session.sampleRate, session.IOBufferDuration * 1000, session.outputVolume * 100, did]);
        });
    };
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center addObserverForName:AVAudioSessionRouteChangeNotification object:nil queue:nil usingBlock:^(NSNotification *n) {
        NSUInteger reason = [n.userInfo[AVAudioSessionRouteChangeReasonKey] unsignedIntegerValue];
        if (reason != AVAudioSessionRouteChangeReasonNewDeviceAvailable && reason != AVAudioSessionRouteChangeReasonOldDeviceUnavailable) return;
        again([NSString stringWithFormat:@"%@ %@", output(n.userInfo[AVAudioSessionRouteChangePreviousRouteKey]),
               reason == AVAudioSessionRouteChangeReasonOldDeviceUnavailable ? @"went" : @"until another came"]);
    }];
    [center addObserverForName:AVAudioSessionInterruptionNotification object:nil queue:nil usingBlock:^(NSNotification *n) {
        if ([n.userInfo[AVAudioSessionInterruptionTypeKey] unsignedIntegerValue] == AVAudioSessionInterruptionTypeEnded) again(@"interruption over");
        else note([NSString stringWithFormat:@"sound: interrupted (reason %@)", n.userInfo[AVAudioSessionInterruptionReasonKey]]);
    }];
}
