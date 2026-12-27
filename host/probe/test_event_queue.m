// Posted events with two waiting threads, as steam_osx's and Chromium's in MacShack: each gets its own, and a post ends its wait.
// clang -fobjc-arc -Ishims/AppKit shims/AppKit/ShackEventQueue.m host/probe/test_event_queue.m -framework Foundation -o /tmp/t && /tmp/t
#import "ShackEventQueue.h"

@interface Event : NSObject <ShackTyped> @property NSUInteger type; @property int from; @end
@implementation Event @end
static Event *event(NSUInteger type, int from) { Event *e = [Event new]; e.type = type; e.from = from; return e; }
static int gFailed;
#define CHECK(x) do { if (!(x)) { gFailed++; printf("FAILED line %d: %s\n", __LINE__, #x); } } while (0)

// nextEventMatchingMask:'s loop
static Event *next(double secs) {
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:secs];
    for (;;) {
        Event *e = ShackEventTake(~0ULL, YES);
        double left = end.timeIntervalSinceNow;
        if (e || left <= 0) return e;
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, left, true);
    }
}

int main(void) { @autoreleasepool {
    CFRunLoopRef mine = CFRunLoopGetCurrent();
    CHECK(!ShackEventPost(event(15, 0), NO, mine));   // no thread waited yet: the caller delivers it itself
    CHECK(!ShackEventTake(~0ULL, YES));
    ShackEventPost(event(15, 1), NO, NULL); ShackEventPost(event(10, 2), NO, NULL); ShackEventPost(event(15, 3), YES, NULL);
    CHECK([ShackEventTake(1ULL << 10, NO) from] == 2 && [ShackEventTake(1ULL << 10, YES) from] == 2 && !ShackEventTake(1ULL << 10, YES));
    CHECK([ShackEventTake(~0ULL, YES) from] == 3 && [ShackEventTake(~0ULL, YES) from] == 1 && !ShackEventTake(~0ULL, YES));

    // the other thread keeps taking whatever it can get, while this one posts to itself and waits
    __block int stolen = 0; __block BOOL stop = NO;
    dispatch_semaphore_t ready = dispatch_semaphore_create(0), done = dispatch_semaphore_create(0);
    __block CFRunLoopRef other = NULL;
    [NSThread detachNewThreadWithBlock:^{
        ShackEventTake(0, NO); other = CFRunLoopGetCurrent(); dispatch_semaphore_signal(ready);
        while (!stop) { Event *e = next(0.002); if (e && e.from != 9) stolen++; }
        dispatch_semaphore_signal(done);
    }];
    dispatch_semaphore_wait(ready, DISPATCH_TIME_FOREVER);
    int lost = 0;
    for (int i = 0; i < 300 && !lost; i++) {
        usleep(300);
        ShackEventPost(event(15, 1), NO, other);
        if (!next(0.5)) lost++;
    }
    CHECK(!lost); CHECK(!stolen);

    // from a thread that never waits: to the app's thread
    dispatch_async(dispatch_get_global_queue(0, 0), ^{ usleep(20000); ShackEventPost(event(15, 7), NO, mine); });
    CHECK(next(2).from == 7);
    stop = YES; dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
    CHECK(!stolen);
    if (!gFailed) printf("event queue ok\n");
    return gFailed != 0;
} }
