#import "ShackRemoteTouch.h"
#import <dlfcn.h>
#import <mach/mach_time.h>

typedef CFTypeRef HIDEvent;
@interface UIApplication (ShackRemoteTouch)
- (void)_enqueueHIDEvent:(HIDEvent)event;
@end
@interface UIWindow (ShackRemoteTouch)
- (uint32_t)_contextId;
@end

static HIDEvent (*gHand)(CFAllocatorRef, uint64_t, uint32_t type, uint32_t index, uint32_t identity, uint32_t mask, uint32_t buttons,
                         double x, double y, double z, double tip, double barrel, Boolean range, Boolean touch, uint32_t options);
static HIDEvent (*gFinger)(CFAllocatorRef, uint64_t, uint32_t index, uint32_t identity, uint32_t mask,
                           double x, double y, double z, double tip, double twist, Boolean range, Boolean touch, uint32_t options);
static void (*gAppend)(HIDEvent, HIDEvent, uint32_t);
static void (*gSetInteger)(HIDEvent, uint32_t field, CFIndex value);
static void (*gSetSender)(HIDEvent, uint64_t);
static void (*gSetWindow)(HIDEvent, uint32_t context, Boolean, Boolean, CFStringRef, double, float);

static BOOL ready(void) {
    static BOOL ok;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *io = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW);
        void *bb = dlopen("/System/Library/PrivateFrameworks/BackBoardServices.framework/BackBoardServices", RTLD_NOW);
        if (!io || !bb) return;
        gHand = dlsym(io, "IOHIDEventCreateDigitizerEvent");
        gFinger = dlsym(io, "IOHIDEventCreateDigitizerFingerEvent");
        gAppend = dlsym(io, "IOHIDEventAppendEvent");
        gSetInteger = dlsym(io, "IOHIDEventSetIntegerValue");
        gSetSender = dlsym(io, "IOHIDEventSetSenderID");
        gSetWindow = dlsym(bb, "BKSHIDEventSetDigitizerInfo");
        ok = gHand && gFinger && gAppend && gSetInteger && gSetSender && gSetWindow && [UIApplication.sharedApplication respondsToSelector:@selector(_enqueueHIDEvent:)]
            && [UIWindow instancesRespondToSelector:@selector(_contextId)];
        if (!ok) NSLog(@"[MacShack] no remote touches on this iOS");
    });
    return ok;
}

BOOL ShackRemoteTouch(UIWindow *window, int finger, int phase, CGPoint p) {
    if (!window || !ready()) return NO;
    uint64_t now = mach_absolute_time();
    uint32_t mask = phase == 1 ? 1 << 2 : 1 << 0 | 1 << 1;   // position, or range and touch
    Boolean down = phase != 2;
    HIDEvent hand = gHand(NULL, now, 3, 0, 0, mask, 0, 0, 0, 0, 0, 0, down, down, 0);
    gSetInteger(hand, 11 << 16 | 25, 1);   // the digitizer is a screen
    HIDEvent tip = gFinger(NULL, now, 20 + finger, 20 + finger, mask, p.x, p.y, 0, 0, 0, down, down, 0);
    gAppend(hand, tip, 0);
    gSetSender(hand, 0x5AC4AC);   // not the device's own digitizer
    gSetWindow(hand, window._contextId, false, false, NULL, 0, 0);
    [UIApplication.sharedApplication _enqueueHIDEvent:hand];
    CFRelease(tip);
    CFRelease(hand);
    return YES;
}
