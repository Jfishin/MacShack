// Mac check of MacShack's Heroic host (host/ShackHeroic.m): its channel driven by a fake Node on the socketpair, with a
// fake tool runner in place of Python. Messages split anywhere (mid-line, mid-character, several per write) arrive
// whole; ipc-invoke reaches Node and ipc-result reaches the page; host calls are answered (an override, the defaults,
// an error for an unknown method, page.load held until the page is there; disk.space, free space as Settings counts
// it); a store tool gets that free space for HOME's volume in its env, never Heroic's own value; a store tool's output arrives as stdout and
// stderr before its exit, and into the tools' log (header, output, exit; secrets masked, the App Group shortened, moved
// to .1 past 4 MB); kill cancels a tool, or quits the game a tool started; a game a tool starts reaches startGame
// through ShackPythonGameStarter (set before Node starts), its call waits for it, a second game meanwhile gets 1, and
// kill of the call calls the quit block, and a kill before the game was marked keeps it from starting; game.start answers once the game ends and game.quit quits it; Play's `run`
// query for a Windows game (install, an Epic game's root as its install, workdir, compat, args, options without
// MacShack's own variables for Node, hud, setup, engine d3dm only when asked); Epic's exchange code and account (its
// id, its display name with spaces) masked in a call's header and output, a link's ?AUTH_PASSWORD=, and Play's run link
// and query as MacShack's play-run.txt notes them and MacShack Play's report (Wine's +seh code= kept); Node is told of
// the D3DMetal engine (MACSHACK_PLAY_D3DM) only while it is installed; protocol requests get Node's response;
// Steam running refuses the start; Node closing the channel ends Heroic once and this process goes on; after an end,
// everStarted stays and a second start is refused (Node runs once per process). Node ending first is checked in a
// second run of this program (`node-ends-first`), a fresh process.
//   clang -fobjc-arc -Ihost host/ShackHeroic.m host/probe/test_heroic_channel.m -framework Foundation -framework Security \
//     -o /tmp/t && /tmp/t
// expect `heroic channel ok`.
#import "ShackHeroic.h"
#import "ShackHome.h"
#import "ShackMask.h"
#import "ShackNode.h"
#import "ShackPython.h"
#import <stdatomic.h>
#import <spawn.h>
#import <sys/mount.h>
#import <sys/socket.h>
#import <sys/wait.h>
extern char **environ;

// What ShackHeroic.m reaches of the iOS host; the probe's blocks stand in for Node, Python and Steam.
NSString *ShackNodePrepare(NSString *nodeBinary, NSError **error) { (void)nodeBinary; (void)error; return nil; }
BOOL ShackNodeStart(NSString *prepared, NSArray<NSString *> *args, NSDictionary<NSString *, NSString *> *env, void (^ended)(int status), NSError **error) {
    (void)prepared; (void)args; (void)env; (void)ended; (void)error; abort();
}
BOOL ShackPythonStart(NSString *home, NSArray<NSString *> *paths, NSError **error) { (void)home; (void)paths; (void)error; abort(); }
int ShackPythonRun(NSString *tool, NSArray<NSString *> *argv, NSDictionary<NSString *, NSString *> *env, int outFd, int errFd, int64_t callID) {
    (void)tool; (void)argv; (void)env; (void)outFd; (void)errFd; (void)callID; abort();
}
void ShackPythonCancel(int64_t callID) { (void)callID; abort(); }
BOOL ShackSteamClientStarted(void) { abort(); }
static NSString *gGroup;
NSString *ShackHomeGroup(void) { return gGroup; }
void ShackRedirectOutput(NSString *logPath) { (void)logPath; }   // the probe's own output stays on the terminal
static atomic_int gQuitRequests;
void ShackPlayRequestQuit(void) { gQuitRequests++; }
int (^ShackPythonGameStarter)(NSDictionary *request);
int ShackHeroicPlayGame(NSDictionary *request, void (^ended)(int status)) { (void)request; (void)ended; abort(); }

static void check(BOOL ok, NSString *what) {
    if (!ok) { fprintf(stderr, "FAIL: %s\n", what.UTF8String); exit(1); }
}

// Turns the main run loop (toPage, onEnded and onPageLoad come on the main queue) until done() or 5 s.
static void waitFor(BOOL (^done)(void), NSString *what) {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:5];
    while (!done()) {
        check(deadline.timeIntervalSinceNow > 0, [@"timed out waiting for " stringByAppendingString:what]);
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.01, true);
    }
}

// The fake Node: what it reads off its end of the socketpair, one JSON object per line.
static int gPeer = -1;
static NSMutableArray<NSDictionary *> *gFromHost;
static void startPeerReader(int fd) {
    gFromHost = [NSMutableArray array];
    [NSThread detachNewThreadWithBlock:^{
        NSMutableData *pending = [NSMutableData data];
        char buffer[4096];
        ssize_t n;
        while ((n = read(fd, buffer, sizeof buffer)) > 0) {
            [pending appendBytes:buffer length:(NSUInteger)n];
            for (;;) {
                const char *bytes = pending.bytes;
                const char *nl = memchr(bytes, '\n', pending.length);
                if (!nl) break;
                NSUInteger len = (NSUInteger)(nl - bytes);
                NSDictionary *msg = [NSJSONSerialization JSONObjectWithData:[pending subdataWithRange:NSMakeRange(0, len)] options:0 error:nil];
                check([msg isKindOfClass:NSDictionary.class], @"the host wrote a line that is not a JSON object");
                @synchronized(gFromHost) { [gFromHost addObject:msg]; }
                [pending replaceBytesInRange:NSMakeRange(0, len + 1) withBytes:NULL length:0];
            }
        }
    }];
}
static void peerWrite(NSData *data) {
    const char *p = data.bytes;
    for (NSUInteger left = data.length; left;) {
        ssize_t n = write(gPeer, p, left);
        check(n > 0, @"write to the host");
        p += n;
        left -= (NSUInteger)n;
    }
}
static NSData *line(NSDictionary *msg) {
    NSMutableData *data = [NSJSONSerialization dataWithJSONObject:msg options:0 error:nil].mutableCopy;
    [data appendBytes:"\n" length:1];
    return data;
}
// Messages the host sent that match, in order.
static NSArray<NSDictionary *> *fromHost(NSPredicate *match) {
    @synchronized(gFromHost) { return [gFromHost filteredArrayUsingPredicate:match]; }
}
static NSDictionary *waitFromHost(NSPredicate *match, NSString *what) {
    __block NSDictionary *found;
    waitFor(^{ return (BOOL)((found = fromHost(match).firstObject) != nil); }, what);
    return found;
}

// The second run: Node ends first (exit parks its thread, so its end of the channel stays open): the host shuts its own
// end, Node's side reads the end, and onEnded gets Node's status.
static int nodeEndsFirst(void) {
    NSString *root = [NSTemporaryDirectory() stringByAppendingPathComponent:[@"heroic-channel-" stringByAppendingString:NSUUID.UUID.UUIDString]];
    NSString *kit = [root stringByAppendingPathComponent:@"kit"];
    gGroup = [root stringByAppendingPathComponent:@"group"];
    check([NSFileManager.defaultManager createDirectoryAtPath:[kit stringByAppendingPathComponent:@"backend"] withIntermediateDirectories:YES attributes:nil error:nil], @"kit folder");
    ShackHeroic *heroic = ShackHeroic.shared;
    __block int endedCount = 0, endedStatus = -99;
    heroic.onEnded = ^(int status) { endedCount++; endedStatus = status; };
    heroic.steamRunning = ^{ return NO; };
    __block void (^nodeEnded)(int);
    heroic.startNode = ^BOOL(NSArray *args, NSDictionary<NSString *, NSString *> *env, void (^ended)(int), NSError **error) {
        (void)args; (void)error;
        check(!env[@"MACSHACK_PLAY_D3DM"], @"no MACSHACK_PLAY_D3DM without the D3DMetal engine");
        gPeer = env[@"MACSHACK_CHANNEL_FD"].intValue;
        nodeEnded = ended;
        return YES;
    };
    NSError *e = nil;
    check([heroic startWithKit:kit error:&e], @"the second run's start");
    nodeEnded(3);
    waitFor(^{ return (BOOL)(endedCount == 1); }, @"onEnded after Node's end");
    check(endedStatus == 3, @"onEnded gets the status Node ended with");
    char byte;
    check(read(gPeer, &byte, 1) == 0, @"Node's side reads the end of the channel");
    waitFor(^{ return (BOOL)!heroic.running; }, @"not running after Node's end");
    [NSFileManager.defaultManager removeItemAtPath:root error:nil];
    return 0;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc > 1 && !strcmp(argv[1], "node-ends-first")) return nodeEndsFirst();
        NSFileManager *fm = NSFileManager.defaultManager;
        NSString *root = [NSTemporaryDirectory() stringByAppendingPathComponent:[@"heroic-channel-" stringByAppendingString:NSUUID.UUID.UUIDString]];
        NSString *kit = [root stringByAppendingPathComponent:@"kit"];
        gGroup = [root stringByAppendingPathComponent:@"group"];
        check([fm createDirectoryAtPath:[kit stringByAppendingPathComponent:@"backend"] withIntermediateDirectories:YES attributes:nil error:nil], @"kit folder");
        check([fm createDirectoryAtPath:gGroup withIntermediateDirectories:YES attributes:nil error:nil], @"group folder");

        ShackHeroic *heroic = ShackHeroic.shared;
        NSString *toolLog = [root stringByAppendingPathComponent:@"Logs/heroic-tools.log"];
        heroic.toolLogPath = toolLog;   // not this Mac's Documents
        __block NSMutableArray<NSDictionary *> *toPage = [NSMutableArray array];
        heroic.toPage = ^(NSDictionary *msg) { check(NSThread.isMainThread, @"toPage on the main thread"); [toPage addObject:msg]; };
        __block int endedCount = 0, endedStatus = -99;
        heroic.onEnded = ^(int status) { check(NSThread.isMainThread, @"onEnded on the main thread"); endedCount++; endedStatus = status; };

        // Steam running: refused, and nothing started.
        __block BOOL nodeStarted = NO;
        heroic.steamRunning = ^{ return YES; };
        heroic.startNode = ^BOOL(NSArray *args, NSDictionary *env, void (^ended)(int), NSError **error) { (void)args; (void)env; (void)ended; (void)error; nodeStarted = YES; return YES; };
        NSError *e = nil;
        check(![heroic startWithKit:kit error:&e] && [e.localizedDescription isEqual:@"Quit Steam first"], @"Steam running refuses Heroic with \"Quit Steam first\"");
        check(!nodeStarted && !heroic.running && !heroic.everStarted, @"a refused start starts no Node");

        // The fake Node: checks how it was started, and keeps its end of the channel and its end callback. The D3DMetal
        // engine is installed, so Node is told MacShack Play (D3DMetal) is there to offer.
        NSString *engine = [gGroup stringByAppendingPathComponent:@"Windows/engine-d3dm"];
        check([fm createDirectoryAtPath:engine withIntermediateDirectories:YES attributes:nil error:nil] &&
              [fm createFileAtPath:[engine stringByAppendingPathComponent:@"MadeiraEngine.dylib"] contents:NSData.data attributes:nil], @"the D3DMetal engine");
        heroic.steamRunning = ^{ return NO; };
        __block void (^nodeEnded)(int);
        heroic.startNode = ^BOOL(NSArray *args, NSDictionary<NSString *, NSString *> *env, void (^ended)(int), NSError **error) {
            (void)error;
            check([args isEqual:@[[kit stringByAppendingPathComponent:@"backend/main.js"], @"--console"]], @"Node's arguments");
            check([env[@"MACSHACK_PLAY_WINE"] isEqual:@"/macshack/play/wine"], @"MACSHACK_PLAY_WINE");
            check([env[@"MACSHACK_PLAY_D3DM"] isEqual:@"1"], @"MACSHACK_PLAY_D3DM=1 while the D3DMetal engine is installed");
            check([env[@"HOME"] isEqual:[gGroup stringByAppendingPathComponent:@"Home"]], @"HOME is <App Group>/Home");
            check(env[@"TMPDIR"].length > 0, @"TMPDIR");
            gPeer = env[@"MACSHACK_CHANNEL_FD"].intValue;
            int type = 0;
            socklen_t len = sizeof type;
            check(gPeer > 2 && getsockopt(gPeer, SOL_SOCKET, SO_TYPE, &type, &len) == 0 && type == SOCK_STREAM, @"MACSHACK_CHANNEL_FD is a socket");
            // Before Node: Heroic's first tool call may start a game.
            check(ShackPythonGameStarter != nil, @"the game starter is set before Node starts");
            nodeEnded = ended;
            return YES;
        };
        check([heroic startWithKit:kit error:&e], [@"start: " stringByAppendingString:e.localizedDescription ?: @""]);
        check(heroic.running, @"running after the start");
        char cwd[PATH_MAX];
        check(getcwd(cwd, sizeof cwd) && [[NSString stringWithUTF8String:cwd].stringByResolvingSymlinksInPath isEqual:[kit stringByAppendingPathComponent:@"backend"].stringByResolvingSymlinksInPath],
              @"working folder is kit/backend");
        check(![heroic startWithKit:kit error:&e] && e, @"a second start while running is refused");
        startPeerReader(gPeer);

        // ipc-invoke from the page reaches Node; Node's ipc-result reaches the page.
        NSDictionary *invoke = @{@"t": @"ipc-invoke", @"id": @7, @"channel": @"ping", @"args": @[@1, @"two"]};
        [heroic fromPage:invoke];
        check([waitFromHost([NSPredicate predicateWithFormat:@"t == 'ipc-invoke'"], @"ipc-invoke at Node") isEqual:invoke], @"ipc-invoke arrives unchanged");
        [heroic fromPage:@{@"t": @"call", @"id": @1, @"method": @"app.quit", @"params": @{}}];   // not the page's to send
        peerWrite(line(@{@"t": @"ipc-result", @"id": @7, @"ok": @YES, @"value": @"pong"}));
        waitFor(^{ return (BOOL)(toPage.count == 1); }, @"ipc-result at the page");
        check([toPage[0] isEqual:(@{@"t": @"ipc-result", @"id": @7, @"ok": @YES, @"value": @"pong"})], @"ipc-result arrives unchanged");

        // Framing: two messages in one write, then one split inside a three-byte character and inside a line.
        NSString *text = @"héllo € \U0001F3AE";
        NSMutableData *two = line(@{@"t": @"ipc-event", @"channel": @"a", @"args": @[]}).mutableCopy;
        [two appendData:line(@{@"t": @"ipc-event", @"channel": @"b", @"args": @[text]})];
        NSData *euro = [@"€" dataUsingEncoding:NSUTF8StringEncoding];
        NSRange cut = [two rangeOfData:euro options:0 range:NSMakeRange(0, two.length)];
        NSUInteger first = cut.location + 1;   // after the euro sign's first byte
        peerWrite([two subdataWithRange:NSMakeRange(0, 10)]);
        usleep(20000);
        peerWrite([two subdataWithRange:NSMakeRange(10, first - 10)]);
        usleep(20000);
        peerWrite([two subdataWithRange:NSMakeRange(first, two.length - first)]);
        waitFor(^{ return (BOOL)(toPage.count == 3); }, @"two ipc-events at the page");
        check([toPage[1][@"channel"] isEqual:@"a"] && [toPage[2][@"args"] isEqual:@[text]], @"split messages arrive whole, characters intact");

        // Host calls: the hostCall override first, then the defaults; unknown methods fail; every call is answered.
        heroic.hostCall = ^id(NSString *method, NSDictionary *params) {
            check(!NSThread.isMainThread, @"hostCall off the main thread");
            if ([method isEqual:@"probe.echo"]) return params;
            if ([method isEqual:@"probe.fail"]) return [NSError errorWithDomain:@"probe" code:1 userInfo:@{NSLocalizedDescriptionKey: @"no"}];
            if ([method isEqual:@"keychain.get"]) return NSNull.null;
            return nil;
        };
        NSMutableData *calls = [NSMutableData data];
        [calls appendData:line(@{@"t": @"call", @"id": @101, @"method": @"probe.echo", @"params": @{@"a": @1}})];
        [calls appendData:line(@{@"t": @"call", @"id": @102, @"method": @"probe.fail", @"params": @{}})];
        [calls appendData:line(@{@"t": @"call", @"id": @103, @"method": @"no.such.method", @"params": @{}})];
        [calls appendData:line(@{@"t": @"call", @"id": @104, @"method": @"dialog.message", @"params": @{@"type": @"info", @"title": @"T", @"message": @"M", @"buttons": @[@"OK", @"Cancel"]}})];
        [calls appendData:line(@{@"t": @"call", @"id": @105, @"method": @"dialog.open", @"params": @{@"properties": @[@"openDirectory"]}})];
        [calls appendData:line(@{@"t": @"call", @"id": @106, @"method": @"keychain.get", @"params": @{@"key": @"safeStorage"}})];
        [calls appendData:line(@{@"t": @"call", @"id": @107, @"method": @"notify", @"params": @{@"title": @"T", @"body": @"B"}})];
        peerWrite(calls);
        NSDictionary *(^result)(int) = ^(int callID) {
            return waitFromHost([NSPredicate predicateWithFormat:@"t == 'result' AND id == %d", callID], [NSString stringWithFormat:@"result %d", callID]);
        };
        check([result(101)[@"ok"] boolValue] && [result(101)[@"value"] isEqual:@{@"a": @1}], @"hostCall's value");
        check(![result(102)[@"ok"] boolValue] && [result(102)[@"error"] isEqual:@"no"], @"hostCall's error");
        check(![result(103)[@"ok"] boolValue] && [result(103)[@"error"] length] > 0, @"an unknown method fails");
        check([result(104)[@"value"] isEqual:@{@"response": @0}], @"dialog.message answers the first button");
        check([result(105)[@"value"] isEqual:(@{@"canceled": @YES, @"filePaths": @[]})], @"dialog.open answers canceled");
        check([result(106)[@"ok"] boolValue] && result(106)[@"value"] == NSNull.null, @"keychain.get's null from hostCall");
        check([result(107)[@"ok"] boolValue], @"notify is answered");
        // disk.space: the volume's size, and free space at least what statvfs has (the important figure counts purgeable
        // space too).
        peerWrite(line(@{@"t": @"call", @"id": @109, @"method": @"disk.space", @"params": @{@"path": gGroup}}));
        peerWrite(line(@{@"t": @"call", @"id": @110, @"method": @"disk.space", @"params": @{@"path": [gGroup stringByAppendingPathComponent:@"no/such/folder"]}}));
        struct statfs fs;
        check(statfs(gGroup.fileSystemRepresentation, &fs) == 0, @"statfs of the group");
        NSDictionary *space = result(109)[@"value"];
        check([space[@"total"] longLongValue] == (long long)fs.f_blocks * fs.f_bsize, @"disk.space's total is the volume's");
        check([space[@"free"] longLongValue] >= (long long)fs.f_bavail * fs.f_bsize - (1LL << 30), @"disk.space's free is at least statvfs's");
        check(![result(110)[@"ok"] boolValue], @"disk.space of a missing folder fails");

        // page.load before the page is there is held, and fires when onPageLoad is set.
        __block int pageLoads = 0;
        peerWrite(line(@{@"t": @"call", @"id": @108, @"method": @"page.load", @"params": @{}}));
        check([result(108)[@"ok"] boolValue], @"page.load is answered");
        heroic.onPageLoad = ^{ check(NSThread.isMainThread, @"onPageLoad on the main thread"); pageLoads++; };
        waitFor(^{ return (BOOL)(pageLoads == 1); }, @"the held page.load");

        // spawn gogdl: the fake runner's output arrives as stdout and stderr, all of it before exit 0.
        NSString *outText = [@"gogdl 1.4.1 €" stringByPaddingToLength:200000 withString:@"éx" startingAtIndex:0];
        NSData *outBytes = [outText dataUsingEncoding:NSUTF8StringEncoding];
        __block NSMutableArray<NSNumber *> *cancelled = [NSMutableArray array];
        // One each: with one semaphore for both, a cancel of 6 could wake 8 instead, whichever began waiting first.
        NSDictionary<NSNumber *, dispatch_semaphore_t> *release = @{@6: dispatch_semaphore_create(0), @8: dispatch_semaphore_create(0)};
        // Call 10 stands for a first tool call on a cold interpreter: a cancel before Python registers it (300 ms) is
        // lost, as ShackPythonCancel loses it.
        dispatch_semaphore_t entered10 = dispatch_semaphore_create(0);
        static atomic_bool cancellable10, cancelled10;
        heroic.runTool = ^int(NSString *tool, NSArray *argv, NSDictionary *env, int outFd, int errFd, int64_t callID) {
            if (callID == 10) {
                dispatch_semaphore_signal(entered10);
                usleep(300000);
                cancellable10 = YES;
                for (int i = 0; i < 300 && !cancelled10; i++) usleep(10000);
                return cancelled10 ? 130 : 0;
            }
            if (callID == 5) {
                check([tool isEqual:@"gogdl"] && [argv isEqual:@[@"--version"]], @"the tool and its arguments");
                check([env[@"A"] isEqual:@"b"] && [env[@"HOME"] isEqual:[gGroup stringByAppendingPathComponent:@"Home"]], @"the call's env with HOME");
                // The host's own figure for HOME's volume, not the stale one in Heroic's env.
                struct statfs home;
                check(statfs([env[@"HOME"] fileSystemRepresentation], &home) == 0, @"statfs of HOME");
                long long freeImportant = [env[@"MACSHACK_HOME_FREE_IMPORTANT"] longLongValue];
                check(freeImportant > 1 && freeImportant >= (long long)home.f_bavail * home.f_bsize - (1LL << 30), @"MACSHACK_HOME_FREE_IMPORTANT is HOME's free space");
                // Written in pieces that cut characters, as a pipe can deliver them.
                const char *p = outBytes.bytes;
                for (NSUInteger at = 0; at < outBytes.length;) {
                    NSUInteger n = MIN((NSUInteger)4093, outBytes.length - at);
                    check(write(outFd, p + at, n) == (ssize_t)n, @"runner write");
                    at += n;
                }
                dprintf(errFd, "warning\n");
                return 0;
            }
            if (callID == 11) {   // what gogdl auth prints, a CDN link, and a last line with no newline
                dprintf(outFd, "{\"access_token\": \"SECRET-A\", \"refresh_token\": \"SECRET-R\", \"user_id\": \"7\"}\n");
                dprintf(errFd, "Connection failed 404 for url: https://cdn.example/token=nva=SECRET-N~dirs=4~token=SECRET-T/x?wsSecret=SECRET-W&b=1\n");
                dprintf(outFd, "tail");
                return 0;
            }
            if (callID == 14) {   // Epic's secrets as legendary can print them: the launch's exchange code, sign-in JSON, CDN links
                dprintf(errFd, "Launch command: Game.exe -AUTH_LOGIN=unused -AUTH_PASSWORD=abc123 -AUTH_TYPE=exchangecode '-epicusername=Some SECRET-U' -epicuserid=SECRET-J\n");
                dprintf(errFd, "{\"code\": \"abc\"}\n");
                dprintf(errFd, "Exchange code: abc\n");
                dprintf(errFd, "https://e.example/m?__token__=exp=1~hmac=abc&ak_token=xyz\n");
                dprintf(errFd, "https://e.example/c?Signature=abc&Expires=1\n");
                dprintf(errFd, "\"displayName\": \"Name\"\n");
                dprintf(errFd, "com.epicgames.launcher://apps/App?AUTH_PASSWORD=SECRET-Q\n");
                dprintf(errFd, "com.epicgames.launcher://apps/App?action=launch&AUTH_PASSWORD=SECRET-A\n");
                dprintf(errFd, "link2ea://launchgame/App?AUTH_TYPE=exchangecode&epicusername=Some+SECRET-V&epicuserid=SECRET-K&epiclocale=en\n");
                return 0;
            }
            if (callID == 16) return 0;   // nile register: only its header is looked at
            if (callID == 12) {   // 5 MB of progress lines
                for (int i = 0; i < 50000; i++) dprintf(errFd, "[PROGRESS] INFO: = Progress: %05d %s\n", i, "................................................................................");
                return 0;
            }
            dispatch_semaphore_wait(release[@(callID)], DISPATCH_TIME_FOREVER);   // 6 and 8: run until cancelled or released
            @synchronized(cancelled) { return [cancelled containsObject:@(callID)] ? 130 : 0; }
        };
        heroic.cancelTool = ^(int64_t callID) {
            if (callID == 10) { if (cancellable10) cancelled10 = YES; return; }
            // The host cancels again until the run returns: only the first one counts here, as in macshack_run.
            @synchronized(cancelled) {
                if ([cancelled containsObject:@(callID)]) return;
                [cancelled addObject:@(callID)];
            }
            dispatch_semaphore_signal(release[@(callID)]);
        };
        peerWrite(line(@{@"t": @"spawn", @"id": @5, @"bin": @"gogdl", @"args": @[@"--version"], @"env": @{@"A": @"b", @"MACSHACK_HOME_FREE_IMPORTANT": @"1"}, @"cwd": NSNull.null}));
        NSDictionary *exit5 = waitFromHost([NSPredicate predicateWithFormat:@"t == 'exit' AND id == 5"], @"exit 5");
        check([exit5[@"code"] isEqual:@0], @"exit code 0");
        NSArray *for5;
        @synchronized(gFromHost) { for5 = [gFromHost filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"id == 5"]]; }
        check(for5.lastObject == exit5, @"nothing for the call after its exit");
        NSMutableString *outSeen = [NSMutableString string], *errSeen = [NSMutableString string];
        for (NSDictionary *m in for5) {
            if ([m[@"t"] isEqual:@"stdout"]) [outSeen appendString:m[@"data"]];
            if ([m[@"t"] isEqual:@"stderr"]) [errSeen appendString:m[@"data"]];
        }
        check([outSeen isEqual:outText], @"stdout whole, characters intact");
        check([errSeen isEqual:@"warning\n"], @"stderr");

        // The tools' log: the call's header, its output, its exit; secrets masked; the App Group shortened; past 4 MB
        // the log moves to .1.
        NSString *logText = [NSString stringWithContentsOfFile:toolLog encoding:NSUTF8StringEncoding error:nil];
        check([logText hasPrefix:@"=== #5 gogdl --version (started "], @"the tools' log starts with call 5's header");
        // The two pipes are read at once, so stderr's line may fall between pieces of stdout's 200 KB line; each switch
        // of stream gets a marker line.
        NSRange header = [logText rangeOfString:@")\n"], exit = [logText rangeOfString:@"=== #5 gogdl exit 0 after "];
        check(header.location != NSNotFound && exit.location != NSNotFound, @"call 5's header and exit in the tools' log");
        NSMutableString *body5 = [logText substringWithRange:NSMakeRange(NSMaxRange(header), exit.location - NSMaxRange(header))].mutableCopy;
        check([body5 replaceOccurrencesOfString:@"--- #5 gogdl stderr\nwarning\n" withString:@"" options:0 range:NSMakeRange(0, body5.length)] == 1,
              @"call 5's stderr after a marker in the tools' log");
        [body5 replaceOccurrencesOfString:@"--- #5 gogdl stdout\n" withString:@"" options:0 range:NSMakeRange(0, body5.length)];
        [body5 replaceOccurrencesOfString:@"\n" withString:@"" options:0 range:NSMakeRange(0, body5.length)];
        check([body5 isEqual:outText], @"call 5's stdout whole in the tools' log");
        peerWrite(line(@{@"t": @"spawn", @"id": @11, @"bin": @"gogdl", @"env": @{}, @"cwd": NSNull.null,
                         @"args": @[@"--auth-config-path", [gGroup stringByAppendingPathComponent:@"Home/heroic/auth.json"], @"auth", @"--code", @"SECRET-C"]}));
        waitFromHost([NSPredicate predicateWithFormat:@"t == 'exit' AND id == 11"], @"exit 11");
        logText = [NSString stringWithContentsOfFile:toolLog encoding:NSUTF8StringEncoding error:nil];
        check(![logText containsString:@"SECRET"], @"no secret reaches the tools' log");
        check([logText containsString:@"=== #11 gogdl --auth-config-path <AppGroup>/Home/heroic/auth.json auth --code <masked> (started "],
              @"call 11's header: the App Group shortened, --code masked");
        check([logText containsString:@"\"access_token\": \"<masked>\", \"refresh_token\": \"<masked>\", \"user_id\": \"7\""], @"auth's tokens masked");
        check([logText containsString:@"--- #11 gogdl stderr\nConnection failed 404 for url: https://cdn.example/token=<masked>~dirs=4~token=<masked>/x?wsSecret=<masked>&b=1\n"],
              @"a CDN link's tokens masked");
        // Under its stream's marker, or right after stdout's first line when stderr's was read before both.
        check([logText containsString:@"\ntail\n=== #11 gogdl exit 0 after "], @"a last line without a newline is kept");
        // A launch's own arguments as Heroic could pass them (its launcher arguments go after the app name): the header
        // goes through the same rules as the output.
        peerWrite(line(@{@"t": @"spawn", @"id": @14, @"bin": @"legendary", @"args": @[@"launch", @"App", @"-AUTH_PASSWORD=SECRET-H"], @"env": @{}, @"cwd": NSNull.null}));
        waitFromHost([NSPredicate predicateWithFormat:@"t == 'exit' AND id == 14"], @"exit 14");
        logText = [NSString stringWithContentsOfFile:toolLog encoding:NSUTF8StringEncoding error:nil];
        check(![logText containsString:@"SECRET"], @"no secret of call 14 reaches the tools' log");
        check([logText containsString:@"=== #14 legendary launch App -AUTH_PASSWORD=<masked> (started "], @"call 14's header: -AUTH_PASSWORD masked");
        check([logText containsString:@"com.epicgames.launcher://apps/App?AUTH_PASSWORD=<masked>\n"
                                       "com.epicgames.launcher://apps/App?action=launch&AUTH_PASSWORD=<masked>\n"
                                       "link2ea://launchgame/App?AUTH_TYPE=exchangecode&epicusername=<masked>&epicuserid=<masked>&epiclocale=en\n"],
              @"a link's ?AUTH_PASSWORD= and &AUTH_PASSWORD= masked, and the account's &epicusername= and &epicuserid=");
        check([logText containsString:@"--- #14 legendary stderr\n"
                                       "Launch command: Game.exe -AUTH_LOGIN=unused -AUTH_PASSWORD=<masked> -AUTH_TYPE=exchangecode '-epicusername=<masked>' -epicuserid=<masked>\n"
                                       "{\"code\": \"<masked>\"}\n"
                                       "Exchange code: <masked>\n"
                                       "https://e.example/m?__token__=<masked>~hmac=<masked>&ak_token=<masked>\n"
                                       "https://e.example/c?Signature=<masked>&Expires=1\n"
                                       "\"displayName\": \"Name\"\n"],
              @"Epic's secrets masked: the launch's -AUTH_PASSWORD and account (its name shell-quoted), a code in JSON, the exchange code, CDN tokens and signatures");
        // Amazon's sign-in: nile register takes the code, its verifier, the device serial and the client id as options.
        peerWrite(line(@{@"t": @"spawn", @"id": @16, @"bin": @"nile", @"env": @{}, @"cwd": NSNull.null,
                         @"args": @[@"register", @"--code", @"C1", @"--code-verifier", @"V1", @"--serial", @"S1", @"--client-id", @"I1"]}));
        waitFromHost([NSPredicate predicateWithFormat:@"t == 'exit' AND id == 16"], @"exit 16");
        logText = [NSString stringWithContentsOfFile:toolLog encoding:NSUTF8StringEncoding error:nil];
        check([logText containsString:@"=== #16 nile register --code <masked> --code-verifier <masked> --serial <masked> --client-id <masked> (started "],
              @"call 16's header: nile register's code, verifier, serial and client id masked");
        peerWrite(line(@{@"t": @"spawn", @"id": @12, @"bin": @"gogdl", @"args": @[@"download"], @"env": @{}, @"cwd": NSNull.null}));
        waitFromHost([NSPredicate predicateWithFormat:@"t == 'exit' AND id == 12"], @"exit 12");
        NSDictionary *logAttrs = [fm attributesOfItemAtPath:toolLog error:nil], *oldAttrs = [fm attributesOfItemAtPath:[toolLog stringByAppendingString:@".1"] error:nil];
        check(oldAttrs.fileSize > 4 << 20 && oldAttrs.fileSize < (4 << 20) + (1 << 17) && logAttrs.fileSize < 2 << 20,
              @"past 4 MB the tools' log moves to .1 and goes on in a new file");
        logText = [NSString stringWithContentsOfFile:toolLog encoding:NSUTF8StringEncoding error:nil];
        check([logText containsString:@"[PROGRESS] INFO: = Progress: 49999 "] && [logText containsString:@"=== #12 gogdl exit 0 after "], @"the new file goes on to call 12's end");

        // kill of a running tool cancels it (exit 130); kill of a call that started a game quits the game instead.
        peerWrite(line(@{@"t": @"spawn", @"id": @6, @"bin": @"legendary", @"args": @[], @"env": @{}, @"cwd": @"/"}));
        peerWrite(line(@{@"t": @"spawn", @"id": @8, @"bin": @"nile", @"args": @[], @"env": @{}, @"cwd": NSNull.null}));
        usleep(100000);
        [heroic setGame:YES forCall:8];
        peerWrite(line(@{@"t": @"kill", @"id": @8, @"signal": @"SIGTERM"}));
        peerWrite(line(@{@"t": @"kill", @"id": @6, @"signal": @"SIGTERM"}));
        check([waitFromHost([NSPredicate predicateWithFormat:@"t == 'exit' AND id == 6"], @"exit 6")[@"code"] isEqual:@130], @"a killed tool exits 130");
        @synchronized(cancelled) { check([cancelled isEqual:@[@6]], @"kill cancels that call only"); }
        check(gQuitRequests == 1, @"kill of a game's call asks Play to quit");
        dispatch_semaphore_signal(release[@8]);
        check([waitFromHost([NSPredicate predicateWithFormat:@"t == 'exit' AND id == 8"], @"exit 8")[@"code"] isEqual:@0], @"the game's call ends on its own");
        // A kill right after the spawn, before the tool's Python call can be cancelled, still ends it: exit 130.
        peerWrite(line(@{@"t": @"spawn", @"id": @10, @"bin": @"gogdl", @"args": @[@"download"], @"env": @{}, @"cwd": NSNull.null}));
        check(!dispatch_semaphore_wait(entered10, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC)), @"call 10 begins");
        peerWrite(line(@{@"t": @"kill", @"id": @10, @"signal": @"SIGTERM"}));
        check([waitFromHost([NSPredicate predicateWithFormat:@"t == 'exit' AND id == 10"], @"exit 10")[@"code"] isEqual:@130], @"an early kill still ends the call with 130");
        check(cancelled10, @"the cancel reached the call once it could be cancelled");
        // A game a tool starts (gogdl launch): the request reaches startGame and the call waits for the game. A second
        // game meanwhile gets 1 at once. kill of the call quits the game (quitGame), and the call exits with its status.
        __block NSDictionary *started;
        __block void (^gameEnded)(int);
        __block atomic_int quits = 0;
        heroic.startGame = ^int(NSDictionary *request, void (^ended)(int)) { started = request; gameEnded = ended; return 0; };
        heroic.quitGame = ^{ quits++; gameEnded(0); };
        int (^previousRunTool)(NSString *, NSArray *, NSDictionary *, int, int, int64_t) = heroic.runTool;
        heroic.runTool = ^int(NSString *tool, NSArray *argv, NSDictionary *env, int outFd, int errFd, int64_t callID) {
            if (callID != 13) return previousRunTool(tool, argv, env, outFd, errFd, callID);
            return ShackPythonGameStarter(@{@"kind": @"windows", @"exe": @"/g/Game.exe", @"args": @[], @"env": @{}, @"cwd": @"/g",
                                            @"prefix": @"/p/pfx", @"call": @13});
        };
        peerWrite(line(@{@"t": @"spawn", @"id": @13, @"bin": @"gogdl", @"args": @[@"launch"], @"env": @{}, @"cwd": NSNull.null}));
        waitFor(^{ return (BOOL)(started != nil); }, @"the game start");
        check([started[@"exe"] isEqual:@"/g/Game.exe"] && [started[@"call"] isEqual:@13], @"startGame gets the tool's request");
        check([heroic gameStart:@{@"kind": @"windows", @"exe": @"/h/Other.exe", @"prefix": @"/q/pfx"}] == 1, @"a second game while one is out gets 1");
        check([started[@"exe"] isEqual:@"/g/Game.exe"], @"the second game never reached startGame");
        usleep(100000);
        check(fromHost([NSPredicate predicateWithFormat:@"t == 'exit' AND id == 13"]).count == 0, @"the game's call waits for the game");
        peerWrite(line(@{@"t": @"kill", @"id": @13, @"signal": @"SIGTERM"}));
        check([waitFromHost([NSPredicate predicateWithFormat:@"t == 'exit' AND id == 13"], @"exit 13")[@"code"] isEqual:@0], @"the game's call exits with the game's status");
        check(quits == 1, @"kill of the game's call calls the quit block");
        // The kit's own game start (game.start, a game Heroic started through Wine) and game.quit, as host calls.
        started = nil;
        peerWrite(line(@{@"t": @"call", @"id": @120, @"method": @"game.start", @"params": @{@"kind": @"windows", @"exe": @"/s/Side.exe", @"args": @[@"-x"], @"env": @{}, @"cwd": NSNull.null, @"prefix": @"/p/pfx"}}));
        waitFor(^{ return (BOOL)(started != nil); }, @"game.start");
        check([started[@"exe"] isEqual:@"/s/Side.exe"], @"game.start's request reaches startGame");
        check(fromHost([NSPredicate predicateWithFormat:@"t == 'result' AND id == 120"]).count == 0, @"game.start answers once the game ends");
        peerWrite(line(@{@"t": @"call", @"id": @121, @"method": @"game.quit", @"params": @{}}));
        check([waitFromHost([NSPredicate predicateWithFormat:@"t == 'result' AND id == 121"], @"game.quit's result")[@"ok"] boolValue], @"game.quit is answered");
        NSDictionary *gameResult = waitFromHost([NSPredicate predicateWithFormat:@"t == 'result' AND id == 120"], @"game.start's result");
        check([gameResult[@"ok"] boolValue] && [gameResult[@"value"] isEqual:@{@"status": @0}] && quits == 2, @"game.quit quits the game, and game.start answers its status");
        // A game that did not start: its errno's status, 1, at once.
        heroic.startGame = ^int(NSDictionary *request, void (^ended)(int)) { (void)request; (void)ended; return ENOEXEC; };
        check([heroic gameStart:@{@"kind": @"mac", @"exe": @"/a/X.app/Contents/MacOS/X"}] == 1, @"a game that did not start gets 1");
        // An early Stop: Heroic's kill lands after the tool's Popen but before its game is marked, so the kill takes the
        // cancel path. The game is then not started at all, and the call ends at once: nothing would quit it later.
        started = nil;
        heroic.startGame = ^int(NSDictionary *request, void (^ended)(int)) { started = request; gameEnded = ended; return 0; };
        dispatch_semaphore_t entered15 = dispatch_semaphore_create(0), killed15 = dispatch_semaphore_create(0);
        heroic.cancelTool = ^(int64_t callID) { if (callID == 15) dispatch_semaphore_signal(killed15); };
        heroic.runTool = ^int(NSString *tool, NSArray *argv, NSDictionary *env, int outFd, int errFd, int64_t callID) {
            if (callID != 15) return previousRunTool(tool, argv, env, outFd, errFd, callID);
            dispatch_semaphore_signal(entered15);
            dispatch_semaphore_wait(killed15, DISPATCH_TIME_FOREVER);
            return ShackPythonGameStarter(@{@"kind": @"windows", @"exe": @"/g/Early.exe", @"args": @[], @"env": @{}, @"cwd": @"/g",
                                            @"prefix": @"/p/pfx", @"call": @15});
        };
        peerWrite(line(@{@"t": @"spawn", @"id": @15, @"bin": @"legendary", @"args": @[@"launch"], @"env": @{}, @"cwd": NSNull.null}));
        check(!dispatch_semaphore_wait(entered15, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC)), @"call 15 begins");
        peerWrite(line(@{@"t": @"kill", @"id": @15, @"signal": @"SIGTERM"}));
        check([waitFromHost([NSPredicate predicateWithFormat:@"t == 'exit' AND id == 15"], @"exit 15")[@"code"] isEqual:@130], @"a game whose call was killed first ends the call with 130");
        check(started == nil, @"the game of a killed call never reached startGame");
        heroic.startGame = ^int(NSDictionary *request, void (^ended)(int)) { started = request; ended(0); return 0; };
        check([heroic gameStart:@{@"kind": @"windows", @"exe": @"/g/Next.exe", @"prefix": @"/p/pfx"}] == 0 && [started[@"exe"] isEqual:@"/g/Next.exe"],
              @"the next game starts (the killed call's game is not counted as out)");

        // Play's query for a Windows game.
        NSString *games = [root stringByAppendingPathComponent:@"Games"], *install = [games stringByAppendingPathComponent:@"Fake Game"];
        NSString *compat = [games stringByAppendingPathComponent:@"Prefixes/1207658924"];
        check([fm createDirectoryAtPath:[install stringByAppendingPathComponent:@"Bin"] withIntermediateDirectories:YES attributes:nil error:nil] &&
              [fm createDirectoryAtPath:[compat stringByAppendingPathComponent:@"pfx"] withIntermediateDirectories:YES attributes:nil error:nil], @"the game's folders");
        [@"{}" writeToFile:[install stringByAppendingPathComponent:@"goggame-1207658924.info"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
        NSDictionary *gameRequest = @{@"kind": @"windows", @"exe": [install stringByAppendingPathComponent:@"Bin/Game.exe"], @"args": @[@"-windowed", @"a b", @"say \"hi\""],
            @"env": @{@"MACSHACK_FPS": @"30", @"D3DM_ENABLE_METALFX": @"1", @"DXMT_LOG_LEVEL": @"none", @"WINEDEBUG": @"-all", @"MTL_HUD_ENABLED": @"1", @"WINEPREFIX": @"x", @"MADEIRA_X": @"two words", @"HOME": @"/h",
                      // what MacShack gave Node, inherited by every tool: not a game setting
                      @"MACSHACK_CHANNEL_FD": @"18", @"MACSHACK_PLAY_WINE": @"/macshack/play/wine", @"MACSHACK_HOME_FREE_IMPORTANT": @"15032385536",
                      @"MACSHACK_PLAY_D3DM": @"1"},
            @"cwd": [install stringByAppendingPathComponent:@"Bin"], @"prefix": [compat stringByAppendingPathComponent:@"pfx"], @"call": NSNull.null};
        NSDictionary *q = [ShackHeroic playQueryForRequest:gameRequest];
        check([q[@"exe"] isEqual:gameRequest[@"exe"]] && [q[@"install"] isEqual:install] && [q[@"compat"] isEqual:compat], @"exe, install (goggame's folder) and compat");
        check([q[@"workdir"] isEqual:[install stringByAppendingPathComponent:@"Bin"]], @"workdir is cwd");
        check([q[@"args"] isEqual:@"-windowed \"a b\" \"say \\\"hi\\\"\""], [@"args joined as Windows reads them: " stringByAppendingString:q[@"args"] ?: @"none"]);
        check([[q[@"options"] componentsSeparatedByString:@" "] isEqual:(@[@"D3DM_ENABLE_METALFX=1", @"DXMT_LOG_LEVEL=none", @"MACSHACK_FPS=30", @"MTL_HUD_ENABLED=1", @"WINEDEBUG=-all"])],
              [@"options: " stringByAppendingString:q[@"options"] ?: @"none"]);
        check([q[@"hud"] isEqual:@"1"] && !q[@"setup"] && !q[@"appid"], @"hud with MTL_HUD_ENABLED=1, no setup without the file");
        // The engine: d3dm only when the request asks for it (the game's Wine is MacShack Play (D3DMetal)).
        check([q[@"engine"] isEqual:@""], @"engine is \"\" for a request without one");
        NSMutableDictionary *engineRequest = [@{@"exe": gameRequest[@"exe"], @"cwd": gameRequest[@"cwd"], @"prefix": gameRequest[@"prefix"], @"engine": @"d3dm"} mutableCopy];
        check([[ShackHeroic playQueryForRequest:engineRequest][@"engine"] isEqual:@"d3dm"], @"engine d3dm reaches Play's query");
        engineRequest[@"engine"] = @"dxmt";
        check([[ShackHeroic playQueryForRequest:engineRequest][@"engine"] isEqual:@""], @"any other engine is \"\"");
        engineRequest[@"engine"] = @"d3dm";
        engineRequest[@"env"] = @{@"MACSHACK_PLAY_D3DM": @"1", @"MACSHACK_FPS": @"30"};
        check([[ShackHeroic playQueryForRequest:engineRequest][@"options"] isEqual:@"MACSHACK_FPS=30"], @"MACSHACK_PLAY_D3DM is MacShack's, not an option for Play");
        NSString *setupFile = [compat stringByAppendingPathComponent:@"macshack-setup.json"];
        [@"[{\"argv\": [\"x.exe\"], \"done\": false}]" writeToFile:setupFile atomically:YES encoding:NSUTF8StringEncoding error:nil];
        check(![ShackHeroic playQueryForRequest:gameRequest][@"setup"], @"no setup when every step is done");
        [@"[{\"argv\": [\"x.exe\"], \"done\": false}, {\"argv\": [\"y.exe\"]}]" writeToFile:setupFile atomically:YES encoding:NSUTF8StringEncoding error:nil];
        check([[ShackHeroic playQueryForRequest:gameRequest][@"setup"] isEqual:setupFile], @"setup while a step is not done");
        // Amazon's variables go to Play in a file next to the setup file (the values may hold spaces and the account's name).
        NSString *amazonFile = [compat stringByAppendingPathComponent:@"macshack-amazon.json"];
        check(!q[@"amazon"] && ![fm fileExistsAtPath:amazonFile], @"no amazon file for a request without Amazon variables");
        NSDictionary *amazonVars = @{@"FUEL_DIR": [root stringByAppendingPathComponent:@"Home/Library/x/Legacy"],
            @"AMAZON_GAMES_SDK_PATH": [root stringByAppendingPathComponent:@"Home/Library/x/Sdk"],
            @"AMAZON_GAMES_FUEL_ENTITLEMENT_ID": @"4f1c-77", @"AMAZON_GAMES_FUEL_PRODUCT_SKU": @"sku1",
            @"AMAZON_GAMES_FUEL_DISPLAY_NAME": @"A B \"C\" \u00e9"};
        NSMutableDictionary *amazonEnv = [gameRequest[@"env"] mutableCopy];
        [amazonEnv addEntriesFromDictionary:amazonVars];
        amazonEnv[@"OTHER"] = @"1";
        NSMutableDictionary *amazonRequest = [gameRequest mutableCopy];
        amazonRequest[@"env"] = amazonEnv;
        NSDictionary *aq = [ShackHeroic playQueryForRequest:amazonRequest];
        NSData *amazonData = [NSData dataWithContentsOfFile:amazonFile];
        id amazonJSON = amazonData ? [NSJSONSerialization JSONObjectWithData:amazonData options:0 error:nil] : nil;
        check([aq[@"amazon"] isEqual:amazonFile] && [amazonJSON isEqual:amazonVars], @"the five Amazon variables are in the file, and only those");
        check([[[fm attributesOfItemAtPath:amazonFile error:nil][NSFilePosixPermissions] description] isEqual:@"384"], @"the Amazon file is 0600");
        check(![aq[@"options"] containsString:@"AMAZON"] && ![aq[@"options"] containsString:@"FUEL"] && ![aq[@"options"] containsString:@"OTHER"],
              @"no Amazon variable in the options");
        check(![ShackHeroic playQueryForRequest:gameRequest][@"amazon"] && ![fm fileExistsAtPath:amazonFile], @"the file goes when the game has no Amazon variables");

        NSMutableDictionary *loose = [gameRequest mutableCopy];
        [fm removeItemAtPath:[install stringByAppendingPathComponent:@"goggame-1207658924.info"] error:nil];
        loose[@"cwd"] = NSNull.null;
        check([[ShackHeroic playQueryForRequest:loose][@"install"] isEqual:[install stringByAppendingPathComponent:@"Bin"]] &&
              ![ShackHeroic playQueryForRequest:loose][@"workdir"], @"without goggame or cwd, install is the exe's folder");
        loose[@"cwd"] = install;
        check([[ShackHeroic playQueryForRequest:loose][@"install"] isEqual:install], @"else cwd when the exe is under it");
        loose[@"exe"] = @"Game.exe";
        check(![ShackHeroic playQueryForRequest:loose], @"no query for an exe that is not absolute");
        // An Epic game: legendary's install folder (the request's root) is the folder linked in, though the game starts
        // two folders below it; a root that does not hold the exe is not.
        NSDictionary *epic = @{@"kind": @"windows", @"exe": @"/g/Game/Bin/Win64/x.exe", @"cwd": @"/g/Game/Bin/Win64", @"root": @"/g/Game",
                               @"prefix": @"/h/Prefixes/App/pfx", @"args": @[@"-AUTH_TYPE=exchangecode", @"-epicusername=Some Name"]};
        q = [ShackHeroic playQueryForRequest:epic];
        check([q[@"install"] isEqual:@"/g/Game"] && [q[@"workdir"] isEqual:@"/g/Game/Bin/Win64"] && [q[@"compat"] isEqual:@"/h/Prefixes/App"],
              [NSString stringWithFormat:@"an Epic game's install is its root, workdir its cwd: %@", q]);
        check([q[@"args"] isEqual:@"-AUTH_TYPE=exchangecode \"-epicusername=Some Name\""], [@"Epic's arguments, a name with a space quoted: " stringByAppendingString:q[@"args"] ?: @"none"]);
        NSMutableDictionary *stray = [epic mutableCopy];
        stray[@"root"] = @"/g/Other";
        check([[ShackHeroic playQueryForRequest:stray][@"install"] isEqual:@"/g/Game/Bin/Win64"], @"a root that does not hold the exe is ignored");
        stray[@"root"] = @"/g/Gam";
        check([[ShackHeroic playQueryForRequest:stray][@"install"] isEqual:@"/g/Game/Bin/Win64"], @"a root that is only a prefix of the exe's path is ignored");

        // Play's run link and query in MacShack's play-run.txt (host/ShackPlay.m), as ShackPlayStart builds and notes
        // them: Epic's exchange code masked, the arguments around it kept. The game still gets the real value.
        NSDictionary *runQuery = @{@"exe": @"/g/Game/Bin/Win64/x.exe",
                                   @"args": @"-AUTH_LOGIN=unused -AUTH_PASSWORD=SECRET-L -AUTH_TYPE=exchangecode \"-epicusername=Some SECRET-N\" -epicuserid=SECRET-I -epiclocale=en"};
        NSURLComponents *link = [NSURLComponents new];
        link.scheme = @"x.play";
        link.host = @"run";
        NSMutableArray<NSURLQueryItem *> *items = [NSMutableArray array];
        [runQuery enumerateKeysAndObjectsUsingBlock:^(NSString *k, NSString *v, BOOL *stop) { (void)stop; [items addObject:[NSURLQueryItem queryItemWithName:k value:v]]; }];
        link.queryItems = items;
        check([link.URL.absoluteString containsString:@"SECRET-L"] && ![link.URL.absoluteString containsString:@"AUTH_PASSWORD="], @"the link encodes '=' (the rules alone would miss it)");
        NSString *shownLink = ShackMaskedURL(link.URL), *shownQuery = ShackMaskSecrets([NSString stringWithFormat:@"MacShack play run %@: pid 1", runQuery]);
        check(![shownLink containsString:@"SECRET"] && ![shownLink containsString:@"Some"] &&
              [shownLink containsString:@"-AUTH_LOGIN=unused -AUTH_PASSWORD=<masked> -AUTH_TYPE=exchangecode \"-epicusername=<masked>\" -epicuserid=<masked> -epiclocale=en"],
              [@"the run link masked (the account's name, spaces and all, and id too): " stringByAppendingString:shownLink]);
        // The query as Play's report notes it is the dictionary's description, its quotes escaped.
        check(![shownQuery containsString:@"SECRET"] && ![shownQuery containsString:@"Some"] &&
              [shownQuery containsString:@"-AUTH_PASSWORD=<masked> -AUTH_TYPE=exchangecode \\\"-epicusername=<masked>\\\" -epicuserid=<masked> -epiclocale=en"],
              [@"the run query masked (the account's name, spaces and all, and id too): " stringByAppendingString:shownQuery]);
        // MacShack Play's own report (play/MacShackPlay.m's note) masks its lines with the same function: the run line
        // and the game's command line it builds from the arguments.
        NSString *playLine = ShackMaskSecrets([NSString stringWithFormat:@"game: \"C:\\g\\x.exe\" %@", runQuery[@"args"]]);
        check(![playLine containsString:@"SECRET"] && ![playLine containsString:@"Some"] && [playLine hasSuffix:@"\"-epicusername=<masked>\" -epicuserid=<masked> -epiclocale=en"],
              [@"Play's report: the account masked: " stringByAppendingString:playLine]);
        check([[link.URL.query stringByRemovingPercentEncoding] containsString:@"-AUTH_PASSWORD=SECRET-L"], @"the link itself carries the real value");
        // Every Play report carries the engine log's tail, where Wine's +seh lines name the exception by its NT status
        // (code=c0000005): a crash's diagnosis, not a secret. A code of any other form is still masked.
        NSString *seh = @"0024:trace:seh:dispatch_exception code=c0000005 flags=0 addr=00006FFFFF0A1234\n"
                        "0024:trace:seh:dispatch_exception code=0x80000003 flags=0\n";
        check([ShackMaskSecrets(seh) isEqual:seh], [@"Wine's +seh lines kept: " stringByAppendingString:ShackMaskSecrets(seh)]);
        check([ShackMaskSecrets(@"x?code=0123456789abcdef0123456789abcdef&y=1 code=c0000005ab")
                  isEqual:@"x?code=<masked>&y=1 code=<masked>"], @"a code that is not an NT status still masked");

        // Amazon's sign-in (nile auth prints this JSON, and the URL carries the client id) and the token response nile
        // register prints as a Python dict: every secret masked, the NT status kept.
        NSString *amazon = ShackMaskSecrets(@"{\"client_id\": \"abc\", \"code_verifier\": \"def\", \"serial\": \"ABC123\", \"url\": "
                                            "\"https://www.amazon.com/ap/signin?openid.return_to=x&client_id=0123abcd&code_challenge=zz\"}");
        check(![amazon containsString:@"abc\""] && ![amazon containsString:@"def"] && ![amazon containsString:@"ABC123"] && ![amazon containsString:@"0123abcd"]
                  && [amazon containsString:@"code_challenge=zz"], [@"Amazon's sign-in JSON masked: " stringByAppendingString:amazon]);
        NSString *registering = ShackMaskSecrets(@"INFO [AUTH_MANAGER]:\t Registerring a device. ID: 4142434445");
        check([registering isEqual:@"INFO [AUTH_MANAGER]:\t Registerring a device. ID: <masked>"], [@"nile's client id line masked: " stringByAppendingString:registering]);
        NSString *tokens = ShackMaskSecrets(@"{'access_token': 'Atna|x', 'refresh_token': 'Atnr|y', 'adp_token': '{enc:z}', 'device_private_key': 'MIIE'}");
        check(![tokens containsString:@"Atna|x"] && ![tokens containsString:@"Atnr|y"] && ![tokens containsString:@"{enc:z}"] && ![tokens containsString:@"MIIE"],
              [@"Amazon's token response masked: " stringByAppendingString:tokens]);
        NSString *regLine = ShackMaskSecrets(@"\"AMAZON_GAMES_FUEL_DISPLAY_NAME\"=\"Ann \\\"Bee\\\" Cole\"");
        check([regLine isEqual:@"\"AMAZON_GAMES_FUEL_DISPLAY_NAME\"=\"<masked>\""], [@"the registry's form masked: " stringByAppendingString:regLine]);
        peerWrite(line(@{@"t": @"spawn", @"id": @9, @"bin": @"sh", @"args": @[], @"env": @{}, @"cwd": NSNull.null}));
        check([waitFromHost([NSPredicate predicateWithFormat:@"t == 'exit' AND id == 9"], @"exit 9")[@"code"] intValue] != 0, @"a binary that is not a store tool fails");

        // protocol: the page's request reaches Node, Node's response comes back.
        __block NSHTTPURLResponse *response;
        __block NSData *body;
        NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:@"imagecache://cover/1.png"]];
        [request setValue:@"image/*" forHTTPHeaderField:@"Accept"];
        [heroic protocolRequest:request reply:^(NSHTTPURLResponse *r, NSData *d) { response = r; body = d; }];
        NSDictionary *asked = waitFromHost([NSPredicate predicateWithFormat:@"t == 'protocol'"], @"protocol at Node");
        check([asked[@"scheme"] isEqual:@"imagecache"] && [asked[@"url"] isEqual:@"imagecache://cover/1.png"] && [asked[@"method"] isEqual:@"GET"] &&
              [asked[@"headers"][@"Accept"] isEqual:@"image/*"], @"the protocol request");
        peerWrite(line(@{@"t": @"response", @"id": asked[@"id"], @"status": @200, @"headers": @{@"content-type": @"image/png"},
                         @"body": [[@"PNG\0bytes" dataUsingEncoding:NSUTF8StringEncoding] base64EncodedStringWithOptions:0]}));
        waitFor(^{ return (BOOL)(response != nil); }, @"the protocol response");
        check(response.statusCode == 200 && [response.allHeaderFields[@"content-type"] isEqual:@"image/png"] &&
              [body isEqual:[@"PNG\0bytes" dataUsingEncoding:NSUTF8StringEncoding]], @"the protocol response's status, headers and body");
        __block NSHTTPURLResponse *unanswered;
        [heroic protocolRequest:request reply:^(NSHTTPURLResponse *r, NSData *d) { (void)d; unanswered = r; }];

        // Node closes the channel, then ends: Heroic ends once, with Node's status, and this process goes on.
        check(heroic.running, @"running until Node ends");
        close(gPeer);
        usleep(200000);
        nodeEnded(0);
        waitFor(^{ return (BOOL)(endedCount == 1); }, @"onEnded");
        check(endedStatus == 0, @"onEnded gets Node's status");
        waitFor(^{ return (BOOL)(unanswered != nil); }, @"the unanswered protocol request");
        check(unanswered.statusCode >= 500, @"a protocol request Node never answered fails");
        waitFor(^{ return (BOOL)!heroic.running; }, @"not running after Node's end");
        [heroic fromPage:invoke];   // after the end: goes nowhere, harmlessly
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.3, false);
        check(endedCount == 1, @"onEnded fires once");

        // After the end: Node stays loaded, so everStarted stays and a second start is refused, starting no Node.
        check(heroic.everStarted, @"everStarted stays after Heroic's end");
        nodeStarted = NO;
        heroic.startNode = ^BOOL(NSArray *args, NSDictionary *env, void (^ended)(int), NSError **error) { (void)args; (void)env; (void)ended; (void)error; nodeStarted = YES; return YES; };
        check(![heroic startWithKit:kit error:&e] && [e.localizedDescription isEqual:@"Heroic already ran; MacShack must restart to run it again."],
              @"a second start after the end is refused");
        check(!nodeStarted && !heroic.running && heroic.everStarted, @"the refused second start starts no Node");
        [fm removeItemAtPath:root error:nil];

        // Node ending first, in a fresh process: this program again.
        pid_t child;
        char *childArgv[] = {argv[0], "node-ends-first", NULL};
        int status = -1;
        check(posix_spawn(&child, argv[0], NULL, NULL, childArgv, environ) == 0 && waitpid(child, &status, 0) == child &&
              WIFEXITED(status) && WEXITSTATUS(status) == 0, @"the node-ends-first run");
        printf("heroic channel ok\n");
    }
    return 0;
}
