// Mac-side check of the virtual HID gamepad (shims/IOKit/ShackHID.m): matching, properties, raw reports in the byte
// layout Unity's XboxOneGampadMacOSWireless reads, element values, queues, type ids.
// clang -fobjc-arc -DSHACK_HID_TEST shims/IOKit/ShackHID.m host/probe/test_shack_hid.m -framework Foundation -framework GameController -o /tmp/t && /tmp/t
// (and again with SHACK_HID_PAD=xbox2016, then SHACK_HID_PAD=xbox360)
#import <Foundation/Foundation.h>
#import <assert.h>
#import <objc/message.h>
#import <dlfcn.h>

void *IOHIDManagerCreate(CFAllocatorRef, uint32_t);
void IOHIDManagerSetDeviceMatchingMultiple(void *, CFArrayRef);
void IOHIDManagerRegisterDeviceMatchingCallback(void *, void (*)(void *, int32_t, void *, void *), void *);
void IOHIDManagerScheduleWithRunLoop(void *, CFRunLoopRef, CFStringRef);
int32_t IOHIDManagerOpen(void *, uint32_t);
CFSetRef IOHIDManagerCopyDevices(void *);
CFTypeRef IOHIDDeviceGetProperty(void *, CFStringRef);
Boolean IOHIDDeviceSetProperty(void *, CFStringRef, CFTypeRef);
void IOHIDDeviceRegisterInputReportCallback(void *, uint8_t *, CFIndex, void (*)(void *, int32_t, void *, uint32_t, uint32_t, uint8_t *, CFIndex), void *);
CFArrayRef IOHIDDeviceCopyMatchingElements(void *, CFDictionaryRef, uint32_t);
int32_t IOHIDDeviceGetValue(void *, void *, void **);
CFIndex IOHIDValueGetIntegerValue(void *);
uint64_t IOHIDValueGetTimeStamp(void *);
void *IOHIDQueueCreate(CFAllocatorRef, void *, CFIndex, uint32_t);
void IOHIDQueueAddElement(void *, void *);
void IOHIDQueueStart(void *);
void IOHIDQueueStop(void *);
CFIndex IOHIDQueueGetDepth(void *);
void *IOHIDQueueCopyNextValueWithTimeout(void *, CFTimeInterval);
void *IOHIDValueGetElement(void *);
CFTypeID IOHIDElementGetTypeID(void);
uint32_t IOHIDElementGetType(void *);
CFArrayRef IOHIDElementGetChildren(void *);
void *IOHIDElementGetParent(void *);
uint32_t IOHIDElementGetCookie(void *);
uint32_t IOHIDElementGetUsagePage(void *);
uint32_t IOHIDElementGetUsage(void *);
uint32_t IOHIDElementGetCollectionType(void *);
int IOServiceGetMatchingServices(uint32_t, CFDictionaryRef, uint32_t *);
uint32_t IOIteratorNext(uint32_t);
int IORegistryEntryGetRegistryEntryID(uint32_t, uint64_t *);
uint32_t IOServiceGetMatchingService(uint32_t, CFDictionaryRef);
int IOObjectRelease(uint32_t);
int IORegistryEntryCreateCFProperties(uint32_t, CFMutableDictionaryRef *, CFAllocatorRef, uint32_t);
void *IOHIDDeviceCreate(CFAllocatorRef, uint32_t);
uint32_t IOHIDDeviceGetService(void *);
void *ShackHIDTestAddPad(void);
void ShackHIDTestSet(void *, float, float, float, BOOL, BOOL, uint32_t);
void ShackHIDTestRemovePads(void);
int IOServiceAddMatchingNotification(struct IONotificationPort *, const char *, CFDictionaryRef, void (*)(void *, uint32_t), void *, uint32_t *);

static void *gMatched; static uint8_t gReport[64]; static CFIndex gReportLen;
static void matched(void *ctx, int32_t r, void *sender, void *dev) { gMatched = dev; }
static void report(void *ctx, int32_t r, void *sender, uint32_t type, uint32_t id, uint8_t *rep, CFIndex len) { gReportLen = len; }
// SDL 2.28 HIDAPI's CallbackIOServiceFunc: it rescans only for entries it drains, so an empty iterator changes nothing
static int gArrivals, gRemovals, gKeyboardArrivals;
static void hidChanged(void *ctx, uint32_t it) { for (uint32_t o; (o = IOIteratorNext(it)); ) { IOObjectRelease(o); ++*(int *)ctx; } }
static void spin(void) { CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.05, false); }
static uint32_t u32(const uint8_t *p) { return p[0] | p[1] << 8 | p[2] << 16 | (uint32_t)p[3] << 24; }
static uint16_t u16(const uint8_t *p) { return p[0] | p[1] << 8; }
static void *element(void *dev, int page, int usage) {
    CFArrayRef a = IOHIDDeviceCopyMatchingElements(dev, (__bridge CFDictionaryRef)@{@"UsagePage": @(page), @"Usage": @(usage)}, 0);
    assert(a && CFArrayGetCount(a) == 1); void *e = (void *)CFArrayGetValueAtIndex(a, 0); CFRelease(a); return e;
}

void ShackHIDTestUnityQueue(void *);
static CFIndex lastOf(void *q, void *e) {   // empties the queue: the element's last value, -1 for none
    CFIndex last = -1;
    for (void *v; (v = IOHIDQueueCopyNextValueWithTimeout(q, 0)); CFRelease(v)) if (IOHIDValueGetElement(v) == e) last = IOHIDValueGetIntegerValue(v);
    return last;
}

// SHACK_HID_PAD=xbox360: the wired Xbox 360 pad as the Mac's 360Controller driver shows it (045e:028e), which older Feral
// games (Batman: Arkham Asylum) know and the Xbox One pads not: HID buttons 1-15 in the driver's order with the D-pad as
// buttons 12-15, signed 16-bit sticks (y grows downward), 8-bit triggers on Z and Rz. Batman reads it through the
// manager's input value callback, keyed by usage page and usage.
void IOHIDManagerRegisterInputValueCallback(void *, void (*)(void *, int32_t, void *, void *), void *);
uint32_t IOHIDElementGetUsagePage(void *);
uint32_t IOHIDElementGetUsage(void *);
CFIndex IOHIDElementGetLogicalMin(void *);
static NSMutableDictionary<NSNumber *, NSNumber *> *gValues;   // (page << 16 | usage) -> latest value from the callback
static void valueArrived(void *ctx, int32_t r, void *sender, void *value) {
    void *e = IOHIDValueGetElement(value);
    gValues[@(IOHIDElementGetUsagePage(e) << 16 | IOHIDElementGetUsage(e))] = @(IOHIDValueGetIntegerValue(value));
}
static void check360(void) {
    gValues = [NSMutableDictionary dictionary];
    void *mgr = IOHIDManagerCreate(NULL, 0);
    IOHIDManagerSetDeviceMatchingMultiple(mgr, (__bridge CFArrayRef)@[@{@"DeviceUsagePage": @1, @"DeviceUsage": @5}]);
    IOHIDManagerRegisterDeviceMatchingCallback(mgr, matched, NULL);
    IOHIDManagerRegisterInputValueCallback(mgr, valueArrived, NULL);
    IOHIDManagerScheduleWithRunLoop(mgr, CFRunLoopGetCurrent(), kCFRunLoopDefaultMode);
    assert(IOHIDManagerOpen(mgr, 0) == 0);
    void *pad = ShackHIDTestAddPad(); spin();
    void *dev = gMatched; assert(dev && dev != pad);   // the manager's own device object for the pad
    assert([(__bridge id)IOHIDDeviceGetProperty(dev, CFSTR("VendorID")) intValue] == 0x45E);
    assert([(__bridge id)IOHIDDeviceGetProperty(dev, CFSTR("ProductID")) intValue] == 0x28E);
    CFArrayRef buttons = IOHIDDeviceCopyMatchingElements(dev, (__bridge CFDictionaryRef)@{@"Type": @2}, 0);
    assert(buttons && CFArrayGetCount(buttons) == 15); CFRelease(buttons);
    CFArrayRef hat = IOHIDDeviceCopyMatchingElements(dev, (__bridge CFDictionaryRef)@{@"UsagePage": @1, @"Usage": @0x39}, 0);
    assert(!hat || CFArrayGetCount(hat) == 0);
    assert(IOHIDElementGetLogicalMin(element(dev, 1, 0x30)) == -32768);
    // left stick full left and up, left trigger full, D-pad up, A + Menu (Start) + View (Back)
    ShackHIDTestSet(dev, -1, 1, 1, YES, NO, 1 << 0 | 1 << 11 | 1 << 16); spin();
    assert([gValues[@(9 << 16 | 1)] intValue] == 1 && [gValues[@(9 << 16 | 9)] intValue] == 1 && [gValues[@(9 << 16 | 10)] intValue] == 1);
    assert([gValues[@(9 << 16 | 12)] intValue] == 1 && !gValues[@(9 << 16 | 15)]);        // D-pad up as button 12, right untouched
    assert([gValues[@(1 << 16 | 0x30)] intValue] == -32768 && [gValues[@(1 << 16 | 0x31)] intValue] == -32768);   // left, up
    assert([gValues[@(1 << 16 | 0x32)] intValue] == 255 && !gValues[@(1 << 16 | 0x35)]);  // LT on Z; RT (Rz) untouched
    void *v; assert(IOHIDDeviceGetValue(dev, element(dev, 1, 0x33), &v) == 0 && IOHIDValueGetIntegerValue(v) == 0);   // RX centered
    ShackHIDTestSet(dev, 1, -1, 0, NO, NO, 0); spin();
    assert([gValues[@(1 << 16 | 0x30)] intValue] == 32767 && [gValues[@(1 << 16 | 0x31)] intValue] == 32767);     // right, down
    assert([gValues[@(9 << 16 | 1)] intValue] == 0 && [gValues[@(9 << 16 | 12)] intValue] == 0);
    ShackHIDTestRemovePads(); spin();
    puts("ShackHID xbox360 checks passed: 045e:028e, 15 buttons with the D-pad, signed sticks, 8-bit triggers, value callbacks.");
}

int main(void) { @autoreleasepool {
    if (getenv("SHACK_HID_PAD") && !strcmp(getenv("SHACK_HID_PAD"), "xbox360")) { check360(); return 0; }
    void *mgr = IOHIDManagerCreate(NULL, 0);
    IOHIDManagerSetDeviceMatchingMultiple(mgr, (__bridge CFArrayRef)@[@{@"DeviceUsagePage": @1, @"DeviceUsage": @4}, @{@"DeviceUsagePage": @1, @"DeviceUsage": @5}]);
    IOHIDManagerRegisterDeviceMatchingCallback(mgr, matched, NULL);
    IOHIDManagerScheduleWithRunLoop(mgr, CFRunLoopGetCurrent(), kCFRunLoopDefaultMode);
    assert(IOHIDManagerOpen(mgr, 0) == 0);
    // A scheduled manager keeps its run loop alive: Unity's input thread schedules its manager, calls CFRunLoopRun(),
    // and quits if that returns. A fresh thread's loop is empty (the main loop always has the dispatch port).
    __block CFRunLoopRunResult threadResult = 0; dispatch_semaphore_t done = dispatch_semaphore_create(0);
    [NSThread detachNewThreadWithBlock:^{
        void *m2 = IOHIDManagerCreate(NULL, 0); IOHIDManagerOpen(m2, 0);
        IOHIDManagerScheduleWithRunLoop(m2, CFRunLoopGetCurrent(), kCFRunLoopDefaultMode);
        threadResult = CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.01, false);
        dispatch_semaphore_signal(done);
    }];
    dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
    assert(threadResult == kCFRunLoopRunTimedOut);
    void *byPage = IOHIDManagerCreate(NULL, 0);      // usage page alone matches through DeviceUsagePairs
    IOHIDManagerSetDeviceMatchingMultiple(byPage, (__bridge CFArrayRef)@[@{@"DeviceUsagePage": @1}]);
    void *keyboards = IOHIDManagerCreate(NULL, 0);   // a keyboard-only manager must not see the pad
    IOHIDManagerSetDeviceMatchingMultiple(keyboards, (__bridge CFArrayRef)@[@{@"DeviceUsagePage": @1, @"DeviceUsage": @6}]);
    IOHIDManagerOpen(keyboards, 0);

    // SDL's HIDAPI is told about HID arrivals and removals through IOKit notifications (Mina the Hollower: a pad connected
    // mid-game was never seen); a keyboard watcher must not hear about the pad
    struct IONotificationPort *port = ((struct IONotificationPort *(*)(uint32_t))dlsym(dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW), "IONotificationPortCreate"))(0);
    uint32_t ignored;
    assert(IOServiceAddMatchingNotification(port, "IOServiceFirstMatch", CFBridgingRetain(@{@"IOProviderClass": @"IOHIDDevice"}), hidChanged, &gArrivals, &ignored) == 0);
    assert(IOServiceAddMatchingNotification(port, "IOServiceTerminate", CFBridgingRetain(@{@"IOProviderClass": @"IOHIDDevice"}), hidChanged, &gRemovals, &ignored) == 0);
    assert(IOServiceAddMatchingNotification(port, "IOServiceFirstMatch", CFBridgingRetain(@{@"IOProviderClass": @"IOHIDDevice", @"PrimaryUsage": @6}), hidChanged, &gKeyboardArrivals, &ignored) == 0);

    void *pad = ShackHIDTestAddPad(); spin();
    void *dev = gMatched; assert(dev && dev != pad);   // the manager's own device object for the pad
    assert(gArrivals == 1 && gRemovals == 0 && gKeyboardArrivals == 0);
    assert(IOHIDManagerCopyDevices(keyboards) == NULL);
    CFSetRef paged = IOHIDManagerCopyDevices(byPage); assert(paged && CFSetGetCount(paged) == 1); CFRelease(paged);
    CFSetRef all = IOHIDManagerCopyDevices(mgr); assert(all && CFSetGetCount(all) == 1); CFRelease(all);
    assert(IOHIDDeviceGetProperty(dev, CFSTR("DeviceUsage")) == NULL);   // real devices only have it inside DeviceUsagePairs
    assert([(__bridge id)IOHIDDeviceGetProperty(dev, CFSTR("VendorID")) intValue] == 1118);
    // SHACK_HID_PAD=xbox2016 (run this check with and without it): the 2016 firmware, 17 HID buttons with View as button 17,
    // which Rewired matches by product id and button count; otherwise 02fd with View on Consumer AC Back
    BOOL pad2016 = getenv("SHACK_HID_PAD") && !strcmp(getenv("SHACK_HID_PAD"), "xbox2016");
    assert([(__bridge id)IOHIDDeviceGetProperty(dev, CFSTR("ProductID")) intValue] == (pad2016 ? 736 : 765));   // both in Unity's XboxOneGampadMacOSWireless list
    CFArrayRef buttons = IOHIDDeviceCopyMatchingElements(dev, (__bridge CFDictionaryRef)@{@"Type": @2}, 0);
    assert(buttons && CFArrayGetCount(buttons) == (pad2016 ? 17 : 16)); CFRelease(buttons);
    NSString *product = (__bridge id)IOHIDDeviceGetProperty(dev, CFSTR("Product"));
    assert([product rangeOfString:@"Xbox.*Wireless Controller" options:NSRegularExpressionSearch].location == 0);

    // Rewired finds the pad again in the IORegistry and makes its own device from the service; other classes are real IOKit
    uint32_t it = 0;
    assert(IOServiceGetMatchingServices(0, CFBridgingRetain(@{@"IOProviderClass": @"IOHIDDevice", @"VendorID": @0x45E, @"ProductID": pad2016 ? @0x2E0 : @0x2FD}), &it) == 0);
    uint32_t service = IOIteratorNext(it);
    assert(service && IOIteratorNext(it) == 0 && IOObjectRelease(it) == 0);
    // SDL's hidapi path ("DevSrvsID:<entry id>"): the entry id, then a lookup by it, gives the same service back.
    uint64_t entryID = 0;
    assert(IORegistryEntryGetRegistryEntryID(service, &entryID) == 0 && entryID);
    assert(IOServiceGetMatchingService(0, CFBridgingRetain(@{@"IORegistryEntryID": @(entryID)})) == service);
    void *made = IOHIDDeviceCreate(NULL, service);
    assert(made && made != dev && IOHIDDeviceGetService(made) == service && IOHIDDeviceGetService(dev) == service);
    // Every reader has a device of its own, as on a Mac. Unity and Rewired both keep their queue as its "DeviceQueueRef":
    // on a shared one Unity read Rewired's queue, and each event reached only one of them (Maniac, 12-31)
    CFSetRef again = IOHIDManagerCopyDevices(mgr), other = IOHIDManagerCopyDevices(byPage); const void *same, *others;
    CFSetGetValues(again, &same); CFSetGetValues(other, &others);
    assert(same == dev && others != dev && others != made); CFRelease(again); CFRelease(other);
    void *q1 = IOHIDQueueCreate(NULL, dev, 10, 0), *q2 = IOHIDQueueCreate(NULL, made, 10, 0);
    IOHIDDeviceSetProperty(dev, CFSTR("DeviceQueueRef"), q1); IOHIDDeviceSetProperty(made, CFSTR("DeviceQueueRef"), q2);
    assert(IOHIDDeviceGetProperty(dev, CFSTR("DeviceQueueRef")) == q1 && IOHIDDeviceGetProperty(made, CFSTR("DeviceQueueRef")) == q2);
    void *x1 = element(dev, 1, 0x30), *x2 = element(made, 1, 0x30); IOHIDQueueAddElement(q1, x1); IOHIDQueueAddElement(q2, x2);
    IOHIDQueueStart(q1); IOHIDQueueStart(q2);
    ShackHIDTestSet(dev, 1, 0, 0, NO, NO, 0); spin(); assert(lastOf(q1, x1) == 65535 && lastOf(q2, x2) == 65535);
    ShackHIDTestSet(dev, 0, 0, 0, NO, NO, 0); spin(); assert(lastOf(q1, x1) == 32768 && lastOf(q2, x2) == 32768);
    IOHIDQueueStop(q1); IOHIDQueueStop(q2); CFRelease(made);
    // Feral's IndirectX (BioShock) matches by PrimaryUsage and reads the service's properties; it has no path for a failed read
    assert(IOServiceGetMatchingServices(0, CFBridgingRetain(@{@"IOProviderClass": @"IOHIDDevice", @"PrimaryUsagePage": @1, @"PrimaryUsage": @5}), &it) == 0);
    assert(IOIteratorNext(it) == service && IOIteratorNext(it) == 0); IOObjectRelease(it);
    CFMutableDictionaryRef regProps = NULL;
    assert(IORegistryEntryCreateCFProperties(service, &regProps, NULL, 0) == 0 && regProps);
    assert([((__bridge NSDictionary *)regProps)[@"ProductID"] intValue] == (pad2016 ? 736 : 765)); CFRelease(regProps);
    assert(IOServiceGetMatchingServices(0, CFBridgingRetain(@{@"IOProviderClass": @"IOHIDDevice", @"ProductID": @0x1234}), &it) == 0 && IOIteratorNext(it) == 0);
    IOObjectRelease(it);
    assert(IOServiceGetMatchingServices(0, CFBridgingRetain(@{@"IOProviderClass": @"IOPlatformExpertDevice"}), &it) == 0);
    uint32_t platform = IOIteratorNext(it);
    assert(platform && platform != service && IOHIDDeviceCreate(NULL, platform) == NULL);
    IOObjectRelease(platform); IOObjectRelease(it);

    IOHIDDeviceRegisterInputReportCallback(dev, gReport, sizeof gReport, report, NULL); spin();
    assert(gReportLen == 18 && gReport[0] == 1 && u16(gReport + 1) == 32768);   // current state arrives on registration
    void *q = IOHIDQueueCreate(NULL, dev, 8, 0); void *hatElem = element(dev, 1, 0x39), *xElem = element(dev, 1, 0x30);
    IOHIDQueueAddElement(q, hatElem); IOHIDQueueAddElement(q, xElem); IOHIDQueueStart(q);
    // a starting queue gets each queued element's current value (centered x, not 0 = full left)
    void *first = IOHIDQueueCopyNextValueWithTimeout(q, 0), *second = IOHIDQueueCopyNextValueWithTimeout(q, 0);
    assert(first && second && IOHIDQueueCopyNextValueWithTimeout(q, 0) == NULL);
    assert(IOHIDValueGetIntegerValue(IOHIDValueGetElement(first) == xElem ? first : second) == 32768); CFRelease(first); CFRelease(second);
    gReportLen = 0;
    // left stick full right + up, left trigger full, d-pad up+right, A + Menu + View
    ShackHIDTestSet(dev, 1, 1, 1, YES, YES, 1 << 0 | 1 << 11 | 1 << 16); spin();
    assert(gReportLen == 18 && gReport[0] == 1);
    assert(u16(gReport + 1) == 65535 && u16(gReport + 3) == 0);        // x right, y up (HID y grows downward)
    assert(u16(gReport + 5) == 32768 && u16(gReport + 7) == 32768);    // right stick centered
    assert(u16(gReport + 9) == 1023 && u16(gReport + 11) == 0);        // triggers: 10 bits
    assert(gReport[13] == 2);                                          // hat north-east
    assert(u32(gReport + 14) == (1u << 0 | 1u << 11 | 1u << 16));      // Unity: buttonSouth bit 0, start bit 11, select bit 16

    void *v; assert(IOHIDDeviceGetValue(dev, element(dev, 9, 1), &v) == 0 && IOHIDValueGetIntegerValue(v) == 1);   // button 1 = A
    assert(IOHIDDeviceGetValue(dev, element(dev, 9, 12), &v) == 0 && IOHIDValueGetIntegerValue(v) == 1);           // button 12 = Menu
    void *view = pad2016 ? element(dev, 9, 17) : element(dev, 0x0C, 0x224);                                        // View: button 17 or AC Back
    assert(IOHIDDeviceGetValue(dev, view, &v) == 0 && IOHIDValueGetIntegerValue(v) == 1);
    assert(IOHIDDeviceGetValue(dev, element(dev, 1, 0x30), &v) == 0 && IOHIDValueGetIntegerValue(v) == 65535);
    void *qv = IOHIDQueueCopyNextValueWithTimeout(q, 0);                // x changed first (element order), then the hat
    assert(qv && IOHIDValueGetElement(qv) == xElem && IOHIDValueGetIntegerValue(qv) == 65535); CFRelease(qv);
    qv = IOHIDQueueCopyNextValueWithTimeout(q, 0);
    assert(qv && IOHIDValueGetElement(qv) == hatElem && IOHIDValueGetIntegerValue(qv) == 2); CFRelease(qv);
    assert(IOHIDQueueCopyNextValueWithTimeout(q, 0) == NULL);           // only queued elements, only changes

    ShackHIDTestSet(dev, 0, 0, 0, NO, NO, 0); spin();
    assert(gReport[13] == 0 && u32(gReport + 14) == 0);
    qv = IOHIDQueueCopyNextValueWithTimeout(q, 0); assert(qv && IOHIDValueGetIntegerValue(qv) == 32768); CFRelease(qv);   // x back to center
    qv = IOHIDQueueCopyNextValueWithTimeout(q, 0); assert(qv && IOHIDValueGetIntegerValue(qv) == 0); CFRelease(qv);       // hat released

    // An Intel game under AArchX reads its clock in nanoseconds; its events come stamped in the same clock
    setenv("OCERZ_JIT_POOL", "test", 1);
    ShackHIDTestSet(dev, 1, 0, 0, NO, NO, 0); spin(); unsetenv("OCERZ_JIT_POOL");
    qv = IOHIDQueueCopyNextValueWithTimeout(q, 0);
    int64_t age = (int64_t)(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - IOHIDValueGetTimeStamp(qv));
    assert(age >= 0 && age < 2000000000LL); CFRelease(qv);
    ShackHIDTestSet(dev, 0, 0, 0, NO, NO, 0); spin(); CFRelease(IOHIDQueueCopyNextValueWithTimeout(q, 0));

    // A full queue (Rewired asks for 10; moving sticks fill it between its reads) never loses an element's last value:
    // A pressed and released, then the stick moving, in a queue of 2. Dropping the oldest lost the release (A stuck,
    // Skate Story 12-09); a superseded value of the same element goes instead.
    void *aElem = element(dev, 9, 1), *small = IOHIDQueueCreate(NULL, dev, 2, 0);
    IOHIDQueueAddElement(small, aElem); IOHIDQueueAddElement(small, xElem); IOHIDQueueStart(small);
    while ((qv = IOHIDQueueCopyNextValueWithTimeout(small, 0))) CFRelease(qv);
    ShackHIDTestSet(dev, 0, 0, 0, NO, NO, 1); spin(); ShackHIDTestSet(dev, 0, 0, 0, NO, NO, 0); spin();
    ShackHIDTestSet(dev, 0.5, 0, 0, NO, NO, 0); spin(); ShackHIDTestSet(dev, 1, 0, 0, NO, NO, 0); spin();
    CFIndex aLast = -1, xLast = -1;
    while ((qv = IOHIDQueueCopyNextValueWithTimeout(small, 0))) {
        if (IOHIDValueGetElement(qv) == aElem) aLast = IOHIDValueGetIntegerValue(qv); else xLast = IOHIDValueGetIntegerValue(qv);
        CFRelease(qv);
    }
    assert(aLast == 0 && xLast == 65535);
    IOHIDQueueStop(small); ShackHIDTestSet(dev, 0, 0, 0, NO, NO, 0); spin();

    // Rewired stops and releases its queue, and its timer polls it once more (Blasphemous): the queue outlives the
    // release and reads empty. MallocScribble=1 makes a freed object fail loudly.
    void *gone = IOHIDQueueCreate(NULL, dev, 8, 0); IOHIDQueueStart(gone); IOHIDQueueStop(gone); CFRelease(gone);
    assert(IOHIDQueueGetDepth(gone) == 8 && IOHIDQueueCopyNextValueWithTimeout(gone, 0) == NULL);

    // Unity's own joystick beside Rewired's queue: the triggers stay in the middle (0 to Unity), the sticks go through;
    // on its own it gets the triggers as they are (Maniac: a released RT pushed the menus' Horizontal axis for good)
    void *rt = element(dev, 2, 0xC5), *unity = IOHIDQueueCreate(NULL, dev, 50, 0), *rewired = IOHIDQueueCreate(NULL, dev, 10, 0);
    ShackHIDTestUnityQueue(unity); IOHIDQueueStop(q);
    IOHIDQueueAddElement(unity, rt); IOHIDQueueAddElement(unity, xElem); IOHIDQueueAddElement(rewired, rt); IOHIDQueueStart(unity);
    ShackHIDTestSet(dev, 0, 0, 1, NO, NO, 0); spin();
    assert(lastOf(unity, rt) == 1023);
    IOHIDQueueStart(rewired); assert(lastOf(unity, rt) == 512 && lastOf(rewired, rt) == 1023);
    ShackHIDTestSet(dev, 1, 0, 0, NO, NO, 0); spin();
    qv = IOHIDQueueCopyNextValueWithTimeout(unity, 0); assert(qv && IOHIDValueGetElement(qv) == xElem && IOHIDValueGetIntegerValue(qv) == 65535); CFRelease(qv);
    assert(IOHIDQueueCopyNextValueWithTimeout(unity, 0) == NULL && lastOf(rewired, rt) == 0);
    IOHIDQueueStop(unity); IOHIDQueueStop(rewired); ShackHIDTestSet(dev, 0, 0, 0, NO, NO, 0); spin();

    // A report queued for an older registration is dropped: SDL's HIDAPI re-registers (or closes) and frees that buffer
    uint8_t stale[18]; memset(stale, 0xAA, sizeof stale);
    IOHIDDeviceRegisterInputReportCallback(dev, stale, sizeof stale, report, NULL);   // queues the current report for stale
    IOHIDDeviceRegisterInputReportCallback(dev, gReport, sizeof gReport, report, NULL); spin();
    for (size_t i = 0; i < sizeof stale; i++) assert(stale[i] == 0xAA);
    assert(gReportLen == 18);

    // GameController is asked about our device, not real IOKit
    assert(((BOOL (*)(id, SEL, id))objc_msgSend)(NSClassFromString(@"GCController"), NSSelectorFromString(@"supportsHIDDevice:"), (__bridge id)dev));

    CFArrayRef els = IOHIDDeviceCopyMatchingElements(dev, NULL, 0);
    void *app = (void *)CFArrayGetValueAtIndex(els, 0);
    assert(IOHIDElementGetType(app) == 513 && IOHIDElementGetUsage(app) == 5 && IOHIDElementGetCollectionType(app) == 1);
    // The tree is the report descriptor's, as on the real pad: each stick in a Pointer collection of its own, the triggers
    // beside them. Rewired numbers its axes by collection: with one flat list it found no right stick and no triggers (Maniac).
    CFArrayRef kids = IOHIDElementGetChildren(app); CFIndex below = CFArrayGetCount(kids);
    for (int i = 0; i < 2; i++) {
        void *stick = (void *)CFArrayGetValueAtIndex(kids, i); CFArrayRef axes = IOHIDElementGetChildren(stick);
        assert(IOHIDElementGetType(stick) == 513 && IOHIDElementGetUsagePage(stick) == 1 && IOHIDElementGetUsage(stick) == 1);
        assert(IOHIDElementGetCollectionType(stick) == 0 && IOHIDElementGetParent(stick) == app && CFArrayGetCount(axes) == 2);
        assert(CFArrayGetValueAtIndex(axes, 0) == element(dev, 1, i ? 0x32 : 0x30) && CFArrayGetValueAtIndex(axes, 1) == element(dev, 1, i ? 0x35 : 0x31));
        assert(IOHIDElementGetParent((void *)CFArrayGetValueAtIndex(axes, 0)) == stick); below += 2;
    }
    assert(CFArrayGetValueAtIndex(kids, 2) == element(dev, 2, 0xC5) && CFArrayGetValueAtIndex(kids, 3) == element(dev, 2, 0xC4));   // LT, RT
    assert(below == CFArrayGetCount(els) - 1);
    NSMutableSet *cookies = [NSMutableSet set]; for (id e in (__bridge NSArray *)els) [cookies addObject:@(IOHIDElementGetCookie((__bridge void *)e))];
    assert((CFIndex)cookies.count == CFArrayGetCount(els));
    assert(CFGetTypeID(app) == IOHIDElementGetTypeID() && IOHIDElementGetTypeID() != 0);   // matches the real IOKit type id
    CFRelease(els);
    ShackHIDTestRemovePads(); spin();
    assert(gRemovals == 1 && gArrivals == 1);
    puts("ShackHID checks passed: matching, open by registry entry id, identity, raw report layout, element values, queues, type ids, arrival/removal notifications.");
}}
