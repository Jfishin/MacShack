#import "PlayPads.h"
#import "../shims/IOKit/ShackPadState.h"
#import <UIKit/UIKit.h>

NSString *PlayPadsShare(mach_port_t port) {
    vm_address_t at = 0;
    kern_return_t kr = MACH_PORT_VALID(port) ? vm_map(mach_task_self(), &at, vm_page_size, 0, VM_FLAGS_ANYWHERE, port, 0, NO, VM_PROT_READ | VM_PROT_WRITE,
                                                      VM_PROT_READ | VM_PROT_WRITE, VM_INHERIT_NONE) : KERN_INVALID_RIGHT;
    if (kr != KERN_SUCCESS) return [NSString stringWithFormat:@"pads for Steam Input: none (%s)", mach_error_string(kr)];
    mach_port_deallocate(mach_task_self(), port);   // the mapping holds the memory
    ShackPadLink *page = (ShackPadLink *)at;
    dispatch_queue_t queue = dispatch_queue_create("macshack.play.pads", dispatch_queue_attr_make_with_qos_class(NULL, QOS_CLASS_USER_INTERACTIVE, 0));
    __block BOOL front = NO;   // on queue
    static dispatch_source_t timer;   // the program's life
    timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, queue);
    dispatch_source_set_timer(timer, DISPATCH_TIME_NOW, 8 * NSEC_PER_MSEC, NSEC_PER_MSEC);   // ShackHID's own rate; read, not handlers: those are the game's
    dispatch_source_set_event_handler(timer, ^{
        if (!front) return;
        PadInput pads[kPadLinkPads];
        uint32_t n = 0;
        for (GCController *c in GCController.controllers) if (n < kPadLinkPads && c.extendedGamepad) ShackPadRead(c.extendedGamepad, &pads[n++]);
        ShackPadLinkWrite(page, pads, n, ShackPadLinkNow());
    });
    dispatch_resume(timer);
    void (^set)(BOOL) = ^(BOOL on) { dispatch_async(queue, ^{ front = on; if (!on) ShackPadLinkWrite(page, NULL, 0, 0); }); };
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:nil usingBlock:^(NSNotification *n) { set(YES); }];
    [center addObserverForName:UIApplicationWillResignActiveNotification object:nil queue:nil usingBlock:^(NSNotification *n) { set(NO); }];
    dispatch_async(dispatch_get_main_queue(), ^{ set(UIApplication.sharedApplication.applicationState == UIApplicationStateActive); });
    return @"pads for Steam Input: shared with MacShack";
}
