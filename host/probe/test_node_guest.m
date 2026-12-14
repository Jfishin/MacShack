// Mac check of Node as a guest (host/ShackNode.m): nodejs.org's node (prep/node/fetch_node.sh) made a macOS dylib as
// ShackPrep makes it one on the device, then run in this process by ShackNodeStart. process.exit and main's return end
// Node only and reach `ended`; the game's end (ShackGuestEnded) is never called; a second start is refused.
//   prep/node/fetch_node.sh && cp build/node/node /tmp/node.dylib && \
//     python3 -c 'import sys; sys.path.insert(0, "prep"); import shackprep; shackprep.exec_to_dylib("/tmp/node.dylib")' && \
//     codesign -f -s - /tmp/node.dylib
//   clang -fobjc-arc -Ihost host/ShackNode.m host/ShackGameLaunch.m host/vendor/fishhook.c host/probe/test_node_guest.m \
//     -framework Foundation -Wl,-undefined,dynamic_lookup -o /tmp/t
//   /tmp/t 3 /tmp/node.dylib prep/node/node-probe.js && /tmp/t 5 /tmp/node.dylib -e 'process.exitCode = 5'
// expect the probe's line, then `node guest ok (status 3)`, then `node guest ok (status 5)` (main returned).
#import "ShackNode.h"
#import "ShackPrep.h"
#import "ShackSigner.h"
#import <stdatomic.h>

// What ShackNodeStart and ShackStartGuest reach of the iOS host (the rest of both files is never called here).
#pragma clang diagnostic ignored "-Wincomplete-implementation"
@implementation ShackPrep
@end
@implementation ShackSigner
@end
void ShackHooksAdoptMainThread(void) {}
void ShackSetGuestCommandLine(int argc, char **argv) { (void)argc; (void)argv; }
static atomic_bool gGameEnded;
void ShackGuestEnded(int code) { (void)code; gGameEnded = YES; }

static void check(BOOL ok, const char *what) { if (!ok) { fprintf(stderr, "FAIL: %s\n", what); exit(1); } }

int main(int argc, char **argv) {
    @autoreleasepool {
        check(argc >= 4, "usage: test_node_guest <expected status> <node.dylib> <node arguments...>");
        int want = atoi(argv[1]);
        NSString *dylib = @(argv[2]);
        NSMutableArray *args = [NSMutableArray array];
        for (int i = 3; i < argc; i++) [args addObject:@(argv[i])];
        dispatch_semaphore_t done = dispatch_semaphore_create(0);
        __block int status = -1;
        NSError *e = nil;
        BOOL ok = ShackNodeStart(dylib, args, @{@"HOME": NSTemporaryDirectory()}, ^(int s) { status = s; dispatch_semaphore_signal(done); }, &e);
        if (!ok) fprintf(stderr, "%s\n", e.localizedDescription.UTF8String);
        check(ok, "ShackNodeStart");
        check(!dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 60 * NSEC_PER_SEC)), "Node ended within 60 s");
        if (status != want) fprintf(stderr, "status %d, want %d\n", status, want);
        check(status == want, "ended got Node's status");
        check(!gGameEnded, "Node's end is not a game's end");
        check(!ShackNodeStart(dylib, args, @{}, ^(int s) { (void)s; }, &e), "a second Node is refused");
        printf("node guest ok (status %d)\n", status);
    }
    return 0;   // this process outlived Node's exit
}
