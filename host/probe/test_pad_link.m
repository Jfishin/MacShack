// Mac check for the pads a game in MacShack Play shares with MacShack's Steam (host/ShackPadLink.m, ShackHID.m's Poll):
// clang -fobjc-arc -DSHACK_HID_TEST -Ihost host/ShackPadLink.m shims/IOKit/ShackHID.m host/probe/test_pad_link.m \
//   -framework Foundation -framework GameController -o /tmp/t && /tmp/t
// Expect `pad link ok`. The memory port is mapped here as Play maps it in its own process (play/PlayPads.m).
#import "ShackPadLink.h"
#import "../../shims/IOKit/ShackPadState.h"
#define CHECK(x) do { if (!(x)) { fprintf(stderr, "FAIL %d: %s\n", __LINE__, #x); return 1; } } while (0)

void *IOHIDManagerCreate(CFAllocatorRef, uint32_t);
void IOHIDManagerSetDeviceMatching(void *, CFDictionaryRef);
CFSetRef IOHIDManagerCopyDevices(void *);
CFArrayRef IOHIDDeviceCopyMatchingElements(void *, CFDictionaryRef, uint32_t);
int32_t IOHIDDeviceGetValue(void *, void *, void **);
CFIndex IOHIDValueGetIntegerValue(void *);
void ShackHIDTestPoll(void);

static void *mgr;
static CFIndex padCount(void) { CFSetRef s = IOHIDManagerCopyDevices(mgr); CFIndex n = s ? CFSetGetCount(s) : 0; if (s) CFRelease(s); return n; }
static CFIndex value(int page, int usage) {   // of the only pad
    CFSetRef s = IOHIDManagerCopyDevices(mgr); const void *dev = NULL; CFSetGetValues(s, &dev); CFRelease(s);
    NSArray *e = CFBridgingRelease(IOHIDDeviceCopyMatchingElements((void *)dev, (__bridge CFDictionaryRef)@{@"UsagePage": @(page), @"Usage": @(usage)}, 0));
    void *v = NULL; IOHIDDeviceGetValue((void *)dev, (__bridge void *)e[0], &v); return IOHIDValueGetIntegerValue(v);
}

int main(void) { @autoreleasepool {
    mgr = IOHIDManagerCreate(NULL, 0); IOHIDManagerSetDeviceMatching(mgr, NULL);
    CHECK(!ShackPadLinkGameInFront());                       // no game asked yet
    mach_port_t port = ShackPadLinkPort();
    CHECK(MACH_PORT_VALID(port));
    vm_address_t at = 0;
    CHECK(vm_map(mach_task_self(), &at, vm_page_size, 0, VM_FLAGS_ANYWHERE, port, 0, NO, VM_PROT_READ | VM_PROT_WRITE, VM_PROT_READ | VM_PROT_WRITE, VM_INHERIT_NONE) == KERN_SUCCESS);
    mach_port_deallocate(mach_task_self(), port);
    ShackPadLink *play = (ShackPadLink *)at;
    ShackHIDTestPoll(); CHECK(padCount() == 0 && !ShackPadLinkGameInFront());   // the game's app is not in front yet

    // The game is in front with one pad this process has never seen (touch controls), RT and A held. Until Steam was told
    // that a game is in front the pad rests: a press would go to the Big Picture behind it.
    PadInput in = {.lx = 1, .rt = 1, .buttons = kA};
    ShackPadLinkWrite(play, &in, 1, ShackPadLinkNow());
    CHECK(ShackPadLinkGameInFront()); ShackHIDTestPoll();
    CHECK(padCount() == 0);
    ShackPadLinkSteamKnows(YES); ShackPadLinkWrite(play, &in, 1, ShackPadLinkNow()); ShackHIDTestPoll();
    CHECK(padCount() == 1 && value(2, 0xC4) == 1023 && value(9, 1) == 1 && value(1, 0x30) == 65535);
    ShackPadLinkSteamKnows(NO); ShackPadLinkWrite(play, &in, 1, ShackPadLinkNow()); ShackHIDTestPoll();
    CHECK(value(2, 0xC4) == 0 && value(9, 1) == 0 && value(1, 0x30) == 32768);

    // A game that left the front, and one that died without a word, hold nothing down
    ShackPadLinkSteamKnows(YES); ShackPadLinkWrite(play, &in, 1, ShackPadLinkNow()); ShackHIDTestPoll(); CHECK(value(9, 1) == 1);
    ShackPadLinkWrite(play, NULL, 0, 0); CHECK(!ShackPadLinkGameInFront()); ShackHIDTestPoll(); CHECK(value(9, 1) == 0);
    ShackPadLinkWrite(play, &in, 1, ShackPadLinkNow()); ShackHIDTestPoll(); CHECK(value(9, 1) == 1);
    usleep(300000); CHECK(!ShackPadLinkGameInFront()); ShackHIDTestPoll(); CHECK(value(9, 1) == 0);

    // More pads than there is room for, and a count that is no count
    play->count = 77; play->at = ShackPadLinkNow(); PadInput pads[kPadLinkPads];
    CHECK(ShackPadLinkRead(play, pads, ShackPadLinkNow()) == kPadLinkPads);
    // A reader never takes a half-written state for a whole one: every field of each write is the same number
    __block atomic_bool stop = false; dispatch_semaphore_t done = dispatch_semaphore_create(0);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{
        for (uint32_t i = 0; !atomic_load(&stop); i++) { float f = i % 1000; PadInput w[2] = {{f, f, f, f, f, f, 0, 0, 0, 0, i % 1000}, {f, f, f, f, f, f, 0, 0, 0, 0, i % 1000}}; ShackPadLinkWrite(play, w, 2, ShackPadLinkNow()); }
        dispatch_semaphore_signal(done);
    });
    int whole = 0;
    for (int i = 0; i < 2000000; i++) {
        if (ShackPadLinkRead(play, pads, ShackPadLinkNow()) != 2) continue;
        whole++; CHECK(pads[0].lx == pads[1].rt && pads[1].buttons == (uint32_t)pads[0].lx);
    }
    atomic_store(&stop, true); dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
    CHECK(whole > 1000);

    ShackPadLinkEnd(); CHECK(padCount() == 0 && !ShackPadLinkGameInFront());   // the pad only the game had goes with it
    CHECK(MACH_PORT_VALID(ShackPadLinkPort()) && !ShackPadLinkGameInFront());  // the next game starts from nothing
    printf("pad link ok\n");
    return 0;
} }
