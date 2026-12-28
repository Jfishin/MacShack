// Mac check that a game's sound goes on when its output changes or a call ends (play/PlaySound.m, and a Mac game's in
// shims/AudioToolbox), with real output units and a real queue (Mac Catalyst), each stopped behind the game's back as iOS
// does it: Madeira's engine's unit, and a Mac game's unit (Unity, Godot), queue (SDL), graph (Unreal; its mixer keeps its
// volume) and OpenAL (Feral). What the game itself stopped or paused stays so, a disposed unit is left alone, and a change of
// the session's category starts nothing. More frames than the game's device buffer come in pieces, whole and in order.
//   M=$(xcrun --sdk macosx --show-sdk-path); C="clang -target arm64-apple-ios26.0-macabi -isysroot $M \
//     -iframework $M/System/iOSSupport/System/Library/Frameworks -fobjc-arc -framework Foundation -framework AVFAudio \
//     -framework AudioToolbox"; $C -dynamiclib shims/AudioToolbox/ShackAudioToolbox.m -o /tmp/t.dylib && \
//     $C -Iplay play/PlaySound.m host/probe/test_sound_follows.m -o /tmp/t && /tmp/t /tmp/t.dylib
// expect `sound follows ok`.
#import <AVFAudio/AVFAudio.h>
#import <dlfcn.h>
#import <stdatomic.h>
#import "PlaySound.h"

static void *g_shim;   // the Mac game's AudioToolbox; plain calls are iOS's, unseen by it
#define MAC(fn) ((__typeof__(&fn))dlsym(g_shim, #fn))

static OSStatus silence(void *count, AudioUnitRenderActionFlags *f, const AudioTimeStamp *t, UInt32 b, UInt32 n, AudioBufferList *io) {
    atomic_fetch_add((atomic_int *)count, 1);
    for (UInt32 i = 0; i < io->mNumberBuffers; i++) memset(io->mBuffers[i].mData, 0, io->mBuffers[i].mDataByteSize);
    return noErr;
}
static AudioUnit unit(atomic_int *count) {
    AudioComponentDescription d = {kAudioUnitType_Output, kAudioUnitSubType_RemoteIO, kAudioUnitManufacturer_Apple};
    AudioUnit u = NULL;
    AudioComponentInstanceNew(AudioComponentFindNext(NULL, &d), &u);
    AURenderCallbackStruct cb = {silence, count};
    AudioUnitSetProperty(u, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &cb, sizeof cb);
    if (AudioUnitInitialize(u)) { fprintf(stderr, "FAIL: no output unit\n"); exit(1); }
    return u;
}
static void again(void *count, AudioQueueRef q, AudioQueueBufferRef b) {
    atomic_fetch_add((atomic_int *)count, 1);
    AudioQueueEnqueueBuffer(q, b, 0, NULL);
}
static AudioQueueRef queue(atomic_int *count) {
    AudioStreamBasicDescription f = {48000, kAudioFormatLinearPCM, kAudioFormatFlagsNativeFloatPacked, 8, 1, 8, 2, 32};
    AudioQueueRef q = NULL;
    AudioQueueNewOutput(&f, again, count, NULL, NULL, 0, &q);
    for (int i = 0; i < 3; i++) {
        AudioQueueBufferRef b;
        AudioQueueAllocateBuffer(q, 4096, &b);
        memset(b->mAudioData, 0, b->mAudioDataByteSize = 4096);
        AudioQueueEnqueueBuffer(q, b, 0, NULL);
    }
    return q;
}

static AUGraph graph(atomic_int *count, AudioUnit *mixer) {   // as Unreal's: the game's callback into a mixer, that into the output
    AudioComponentDescription o = {kAudioUnitType_Output, 'def ', kAudioUnitManufacturer_Apple},
        x = {kAudioUnitType_Mixer, kAudioUnitSubType_MultiChannelMixer, kAudioUnitManufacturer_Apple};
    AUGraph g;
    AUNode out, mix;
    AURenderCallbackStruct cb = {silence, count};
    if (MAC(NewAUGraph)(&g) || MAC(AUGraphAddNode)(g, &o, &out) || MAC(AUGraphAddNode)(g, &x, &mix) || MAC(AUGraphOpen)(g) ||
        MAC(AUGraphConnectNodeInput)(g, mix, 0, out, 0) || MAC(AUGraphSetNodeInputCallback)(g, mix, 0, &cb) ||
        MAC(AUGraphNodeInfo)(g, mix, NULL, mixer) || MAC(AUGraphInitialize)(g) ||
        AudioUnitSetParameter(*mixer, kMultiChannelMixerParam_Volume, kAudioUnitScope_Input, 0, 0.25, 0) || MAC(AUGraphStart)(g)) {
        fprintf(stderr, "FAIL: no graph\n");
        exit(1);
    }
    return g;
}

// What a game answers: its frames numbered, and how many it was asked for at most.
static UInt32 g_most, g_next;
static BOOL g_late;
static OSStatus numbered(void *ref, AudioUnitRenderActionFlags *f, const AudioTimeStamp *t, UInt32 b, UInt32 n, AudioBufferList *io) {
    g_most = MAX(g_most, n);
    g_late |= t->mSampleTime != g_next;
    static float own[4096];
    if (g_next == 512) io->mBuffers[1].mData = own;   // the second piece's right side in the game's own memory
    for (UInt32 i = 0; i < n; i++) for (UInt32 c = 0; c < io->mNumberBuffers; c++) ((float *)io->mBuffers[c].mData)[i] = g_next + i;
    if (g_next) *f |= kAudioUnitRenderAction_OutputIsSilence;   // all but the first piece
    g_next += n;
    return noErr;
}
static void pieces(void) {
    AudioComponentDescription d = {kAudioUnitType_Output, kAudioUnitSubType_GenericOutput, kAudioUnitManufacturer_Apple};
    AudioUnit u = NULL;
    AudioComponentInstanceNew(AudioComponentFindNext(NULL, &d), &u);
    AudioStreamBasicDescription f = {48000, kAudioFormatLinearPCM, kAudioFormatFlagsNativeFloatPacked | kAudioFormatFlagIsNonInterleaved, 4, 1, 4, 2, 32};
    AURenderCallbackStruct cb = {numbered, NULL};
    AudioUnitSetProperty(u, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &f, sizeof f);
    AudioUnitSetProperty(u, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 0, &f, sizeof f);
    MAC(AudioUnitSetProperty)(u, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &cb, sizeof cb);
    UInt32 max = 4096;
    AudioUnitSetProperty(u, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &max, sizeof max);
    AudioUnitInitialize(u);
    static float left[1200], right[1200];
    struct { UInt32 n; AudioBuffer b[2]; } io = {2, {{1, sizeof left, left}, {1, sizeof right, right}}};
    AudioTimeStamp t = {.mFlags = kAudioTimeStampSampleTimeValid};
    AudioUnitRenderActionFlags flags = 0;
    OSStatus s = AudioUnitRender(u, &flags, &t, 0, 1200, (AudioBufferList *)&io);
    BOOL whole = g_next == 1200;
    for (int i = 0; i < 1200; i++) whole &= ((float *)io.b[0].mData)[i] == i && ((float *)io.b[1].mData)[i] == i;
    if (!s && whole && g_most == 512 && !g_late && !(flags & kAudioUnitRenderAction_OutputIsSilence)) return;
    fprintf(stderr, "FAIL: 1200 frames in pieces of 512 (status %d, at most %u, %u in all, whole %d, late %d, flags %x)\n", (int)s, g_most, g_next, whole, g_late, flags);
    exit(1);
}

// OpenAL's offset in a looping sound; it moves while that plays.
static unsigned g_source;
static void openAL(void) {
    dlopen("/System/Library/Frameworks/OpenAL.framework/OpenAL", RTLD_NOW | RTLD_GLOBAL);
    static short samples[48000];
    unsigned buffer = 0;
    void *(*open)(const char *) = dlsym(RTLD_DEFAULT, "alcOpenDevice"), *(*create)(void *, const int *) = dlsym(RTLD_DEFAULT, "alcCreateContext");
    char (*make)(void *) = dlsym(RTLD_DEFAULT, "alcMakeContextCurrent");
    make(create(open(NULL), NULL));
    ((void (*)(int, unsigned *))dlsym(RTLD_DEFAULT, "alGenBuffers"))(1, &buffer);
    ((void (*)(unsigned, int, const void *, int, int))dlsym(RTLD_DEFAULT, "alBufferData"))(buffer, 0x1101, samples, sizeof samples, 48000);
    ((void (*)(int, unsigned *))dlsym(RTLD_DEFAULT, "alGenSources"))(1, &g_source);
    void (*set)(unsigned, int, int) = dlsym(RTLD_DEFAULT, "alSourcei");
    set(g_source, 0x1009, buffer);   // AL_BUFFER
    set(g_source, 0x1007, 1);        // AL_LOOPING
    ((void (*)(unsigned))dlsym(RTLD_DEFAULT, "alSourcePlay"))(g_source);
}
static void checkOpenAL(const char *what) {
    void (*get)(unsigned, int, int *) = dlsym(RTLD_DEFAULT, "alGetSourcei");
    int a = -1, b = -1, state = 0;
    get(g_source, 0x1025, &a);   // AL_SAMPLE_OFFSET
    usleep(300000);
    get(g_source, 0x1025, &b);
    get(g_source, 0x1010, &state);
    if (a != b && state == 0x1012) return;   // AL_PLAYING
    fprintf(stderr, "FAIL: OpenAL %s (%d, %d, state %x)\n", what, a, b, state);
    exit(1);
}

static BOOL plays(atomic_int *count) {
    usleep(200000);   // what was under way when it stopped
    int before = atomic_load(count);
    usleep(400000);
    return atomic_load(count) > before;
}
static void check(atomic_int *count, BOOL want, const char *what) {
    if (plays(count) == want) return;
    fprintf(stderr, "FAIL: %s\n", what);
    exit(1);
}
static NSString *g_line;
static void changed(AVAudioSessionRouteChangeReason reason) {
    [NSNotificationCenter.defaultCenter postNotificationName:AVAudioSessionRouteChangeNotification object:nil userInfo:@{AVAudioSessionRouteChangeReasonKey: @(reason)}];
    usleep(1200000);
}

int main(int argc, char **argv) {
    @autoreleasepool {
        g_shim = dlopen(argc > 1 ? argv[1] : "", RTLD_NOW | RTLD_GLOBAL);
        if (!g_shim) { fprintf(stderr, "FAIL: %s\n", dlerror()); return 1; }
        PlaySoundFollow(^(NSString *line) { @synchronized(NSNull.null) { g_line = line; } });
        static atomic_int engine, mac, song, quiet, paused, gone, unreal;
        AudioUnit e = unit(&engine), m = unit(&mac), q = unit(&quiet), d = unit(&gone);
        AudioQueueRef s = queue(&song), p = queue(&paused);
        AudioUnit mixer;
        AUGraph g = graph(&unreal, &mixer);
        openAL();
        if (PlaySoundUnitStart(e) || MAC(AudioOutputUnitStart)(m) || MAC(AudioOutputUnitStart)(q) || MAC(AudioOutputUnitStart)(d) ||
            MAC(AudioQueueStart)(s, NULL) || MAC(AudioQueueStart)(p, NULL)) { fprintf(stderr, "FAIL: nothing starts\n"); return 1; }
        check(&engine, YES, "the engine's unit plays"); check(&mac, YES, "the Mac game's unit plays"); check(&song, YES, "its queue plays"); check(&unreal, YES, "its graph plays"); checkOpenAL("plays");
        MAC(AudioOutputUnitStop)(q); MAC(AudioQueuePause)(p); MAC(AudioComponentInstanceDispose)(d);   // the game does

        void (^iOSStops)(void) = ^{ AudioOutputUnitStop(e); AudioOutputUnitStop(m); AudioQueuePause(s); AUGraphStop(g); };
        iOSStops();
        changed(AVAudioSessionRouteChangeReasonCategoryChange);
        check(&engine, NO, "a category change starts nothing"); check(&mac, NO, "nor the Mac game's unit"); check(&song, NO, "nor its queue"); check(&unreal, NO, "nor its graph");
        changed(AVAudioSessionRouteChangeReasonOldDeviceUnavailable);
        printf("%s\n", g_line.UTF8String);
        check(&engine, YES, "the engine's unit after the monitor went"); check(&mac, YES, "the Mac game's unit after it"); check(&song, YES, "its queue after it"); check(&unreal, YES, "its graph after it"); checkOpenAL("after it");
        AudioUnitParameterValue volume = 0;
        AudioUnitGetParameter(mixer, kMultiChannelMixerParam_Volume, kAudioUnitScope_Input, 0, &volume);
        if (volume != 0.25f) { fprintf(stderr, "FAIL: the mixer forgot its volume (%g)\n", volume); return 1; }
        check(&quiet, NO, "a unit the game stopped"); check(&paused, NO, "a queue the game paused");

        iOSStops();
        [NSNotificationCenter.defaultCenter postNotificationName:AVAudioSessionInterruptionNotification object:nil
                                                        userInfo:@{AVAudioSessionInterruptionTypeKey: @(AVAudioSessionInterruptionTypeEnded)}];
        usleep(1200000);
        check(&engine, YES, "the engine's unit after a call"); check(&mac, YES, "the Mac game's unit after a call"); check(&song, YES, "its queue after a call"); check(&unreal, YES, "its graph after a call");

        pieces();

        PlaySoundUnitStop(e);
        changed(AVAudioSessionRouteChangeReasonNewDeviceAvailable);
        check(&engine, NO, "a unit the engine stopped");
        printf("sound follows ok\n");
    }
    return 0;
}
