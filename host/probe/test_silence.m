// Mac check of the silence that keeps MacShack and MacShack Play running in the background (host/ShackSilence.m), with the
// real AVAudioEngine and AVAudioSession (Mac Catalyst): asked twice it plays once; it is on again after a call or Siri and
// after the sound hardware changed, which both stop the engine, but not when a call begins, nor for another engine's
// change; after its stop nothing brings it back, and it can be started again.
//   M=$(xcrun --sdk macosx --show-sdk-path); clang -target arm64-apple-ios26.0-macabi -isysroot $M \
//     -iframework $M/System/iOSSupport/System/Library/Frameworks -fobjc-arc -Ihost host/ShackSilence.m \
//     host/probe/test_silence.m -framework Foundation -framework AVFAudio -o /tmp/t && /tmp/t
// expect `silence ok`.
#import <AVFAudio/AVFAudio.h>
#import <objc/runtime.h>
#import "ShackSilence.h"

static AVAudioEngine *gEngine;   // the one it started
static BOOL (*gStart)(id, SEL, NSError **);
static BOOL started(id engine, SEL cmd, NSError **error) { gEngine = engine; return gStart(engine, cmd, error); }

static dispatch_queue_t gQueue;
static NSMutableArray<NSString *> *gSaid;
static void settle(void) { usleep(50000); dispatch_sync(gQueue, ^{}); }
static void check(BOOL running, NSUInteger said, const char *what) {
    settle();
    if (gEngine.isRunning == running && gSaid.count == said && [gSaid.lastObject isEqual:@"playing"]) return;
    fprintf(stderr, "FAIL: %s (%s, said %s)\n", what, gEngine.isRunning ? "running" : "not running", [gSaid componentsJoinedByString:@", "].UTF8String);
    exit(1);
}
static void tell(NSNotificationName name, id object, NSDictionary *info) { [NSNotificationCenter.defaultCenter postNotificationName:name object:object userInfo:info]; }
static void call(AVAudioSessionInterruptionType type) {
    tell(AVAudioSessionInterruptionNotification, AVAudioSession.sharedInstance, @{AVAudioSessionInterruptionTypeKey: @(type)});
}

int main(void) {
    @autoreleasepool {
        gStart = (void *)method_setImplementation(class_getInstanceMethod(AVAudioEngine.class, @selector(startAndReturnError:)), (IMP)started);
        gQueue = dispatch_queue_create("silence", NULL);
        gSaid = [NSMutableArray array];
        void (^start)(void) = ^{ dispatch_sync(gQueue, ^{ ShackSilenceStart(gQueue, ^(NSString *words) { [gSaid addObject:words]; }); }); };
        start();
        check(YES, 1, "it plays");
        start();
        check(YES, 1, "once");
        [gEngine stop];   // iOS does
        call(AVAudioSessionInterruptionTypeBegan);
        check(NO, 1, "a call begins");
        call(AVAudioSessionInterruptionTypeEnded);
        check(YES, 2, "on again after the call");
        [gEngine stop];
        tell(AVAudioEngineConfigurationChangeNotification, gEngine, nil);
        check(YES, 3, "on again with other sound hardware");
        tell(AVAudioEngineConfigurationChangeNotification, [AVAudioEngine new], nil);
        check(YES, 3, "another engine's change");
        dispatch_sync(gQueue, ^{ ShackSilenceStop(); });
        call(AVAudioSessionInterruptionTypeEnded);
        tell(AVAudioEngineConfigurationChangeNotification, gEngine, nil);
        check(NO, 3, "nothing brings it back after its stop");
        start();
        check(YES, 4, "started again");
        dispatch_sync(gQueue, ^{ ShackSilenceStop(); });
        printf("silence ok\n");
    }
    return 0;
}
