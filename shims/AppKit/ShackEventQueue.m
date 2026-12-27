#import "ShackEventQueue.h"
#import <pthread.h>

@interface ShackPump : NSObject { @public CFRunLoopRef loop; CFRunLoopSourceRef wake; NSMutableArray<id<ShackTyped>> *events; } @end
@implementation ShackPump @end

static pthread_mutex_t gLock = PTHREAD_MUTEX_INITIALIZER;
static NSMutableArray<ShackPump *> *gPumps;   // one or two; they live as long as the process
static ShackPump *gLast;

static void Wake(void *info) {}
static ShackPump *PumpOf(CFRunLoopRef loop) { for (ShackPump *p in gPumps) if (p->loop == loop) return p; return nil; }

id ShackEventTake(unsigned long long mask, BOOL dequeue) {
    CFRunLoopRef loop = CFRunLoopGetCurrent();
    id found = nil;
    pthread_mutex_lock(&gLock);
    ShackPump *p = PumpOf(loop);
    if (!p) {   // a source, not CFRunLoopStop: a post that lands before the loop starts still ends its wait
        if (!gPumps) gPumps = [NSMutableArray array];
        CFRunLoopSourceContext ctx = { .perform = Wake };
        p = [ShackPump new]; p->loop = (CFRunLoopRef)CFRetain(loop); p->events = [NSMutableArray array];
        p->wake = CFRunLoopSourceCreate(NULL, 0, &ctx);
        CFRunLoopAddSource(loop, p->wake, kCFRunLoopCommonModes);
        [gPumps addObject:p];
    }
    gLast = p;
    for (NSUInteger i = 0; i < p->events.count && !found; i++) {
        if (!(mask & (1ULL << p->events[i].type))) continue;
        found = p->events[i];
        if (dequeue) [p->events removeObjectAtIndex:i];
    }
    pthread_mutex_unlock(&gLock);
    return found;
}

BOOL ShackEventPost(id<ShackTyped> event, BOOL atStart, CFRunLoopRef app) {
    pthread_mutex_lock(&gLock);
    ShackPump *p = PumpOf(CFRunLoopGetCurrent()) ?: PumpOf(app) ?: gLast;
    if (p) [p->events insertObject:event atIndex:atStart ? 0 : p->events.count];
    pthread_mutex_unlock(&gLock);
    if (!p) return NO;
    CFRunLoopSourceSignal(p->wake); CFRunLoopWakeUp(p->loop);
    return YES;
}
