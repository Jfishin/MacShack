#import "ShackHeroic.h"
#import "ShackGameLaunch.h"
#import "ShackHome.h"
#import "ShackLoader.h"
#import "ShackMask.h"
#import "ShackNode.h"
#import "ShackPlay.h"
#import "ShackPython.h"
#import <Security/Security.h>
#import <pthread.h>
#import <stdatomic.h>
#import <sys/socket.h>
#import <sys/stat.h>
#if TARGET_OS_IOS
#import <UIKit/UIKit.h>
#endif

// What MacShack gives Node beyond HOME and TMPDIR: the channel's fd, MacShack Play's Wine path, and "1" while the
// D3DMetal engine is installed, which makes Heroic offer MacShack Play (D3DMetal) as a game's Wine. Every tool Heroic
// starts inherits them, so they reach a game's request too; they are MacShack's own, never a game's setting for Play.
static NSString *const NodeChannelVariable = @"MACSHACK_CHANNEL_FD", *const NodePlayWineVariable = @"MACSHACK_PLAY_WINE",
                *const NodePlayD3DMVariable = @"MACSHACK_PLAY_D3DM";
// What MacShack gives each store tool call: free bytes on HOME's volume as Settings counts them (VolumeSpace), which the
// kit's Python makes shutil.disk_usage report (heroic-kit/python/macshack_run.py). A game the tool starts inherits it,
// so it is MacShack's own too, never a setting for Play.
static NSString *const ToolHomeFreeVariable = @"MACSHACK_HOME_FREE_IMPORTANT";

// A volume's size and its free space as Settings counts it: volumeAvailableCapacityForImportantUsage, which includes
// what iOS purges on demand (caches) for something the person asked for, as Apple advises for a download. statvfs, and
// so the tools' own count and df's, has only what is free right now: gogdl refused a 2.9 GB game on an iPad whose
// Settings showed 14 GB. The larger of the two, should the important figure be missing. nil when the path cannot be
// read. Computed when asked, since iOS's purgeable space changes as it goes.
static NSDictionary<NSString *, NSNumber *> *VolumeSpace(NSString *path) {
    if (![path isKindOfClass:NSString.class] || !path.length) return nil;
    NSDictionary *v = [[NSURL fileURLWithPath:path] resourceValuesForKeys:@[NSURLVolumeTotalCapacityKey, NSURLVolumeAvailableCapacityKey,
                                                                           NSURLVolumeAvailableCapacityForImportantUsageKey] error:nil];
    NSNumber *total = v[NSURLVolumeTotalCapacityKey];
    if (!total) return nil;
    long long now = [v[NSURLVolumeAvailableCapacityKey] longLongValue], important = [v[NSURLVolumeAvailableCapacityForImportantUsageKey] longLongValue];
    return @{@"total": total, @"free": @(MAX(now, important))};
}

static NSError *err(NSString *msg) { return [NSError errorWithDomain:@"MacShack" code:1 userInfo:@{NSLocalizedDescriptionKey: msg}]; }

// The longest prefix of bytes that ends on a whole UTF-8 character: a pipe read can end inside one.
static NSUInteger WholeUTF8(const uint8_t *b, NSUInteger n) {
    for (NSUInteger i = 1; i <= 3 && i <= n; i++) {
        uint8_t c = b[n - i];
        if ((c & 0xC0) == 0x80) continue;   // a continuation byte: its lead is further back
        NSUInteger need = c >= 0xF0 ? 4 : c >= 0xE0 ? 3 : c >= 0xC0 ? 2 : 1;
        return need > i ? n - i : n;
    }
    return n;
}

static NSString *Text(const void *bytes, NSUInteger n) {
    // The tools write UTF-8 (Python's utf8_mode); bytes that are not still reach Heroic's log, as Latin-1, rather than
    // vanish.
    return [[NSString alloc] initWithBytes:bytes length:n encoding:NSUTF8StringEncoding]
        ?: [[NSString alloc] initWithBytes:bytes length:n encoding:NSISOLatin1StringEncoding];
}

static NSArray<NSString *> *Strings(id list) {
    if (![list isKindOfClass:NSArray.class]) return @[];
    return [list filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(id item, NSDictionary *b) { (void)b; return [item isKindOfClass:NSString.class]; }]];
}

#pragma mark The tools' log

// A call's arguments for its header: the App Group's long path shortened, the values of secret options masked, and the
// whole through ShackMaskSecrets (ShackMask.h), as the output is: an argument can carry a secret in a form of its own
// (Heroic's launcher arguments, -AUTH_PASSWORD=).
static NSString *LogArgs(NSArray<NSString *> *args, NSString *_Nullable group) {
    static NSArray<NSString *> *secret;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ secret = @[@"--code", @"--password", @"--sid", @"--token", @"--client-secret", @"--refresh-token", @"--code-verifier", @"--serial", @"--client-id"]; });
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    BOOL maskNext = NO;
    for (NSString *arg in args) {
        NSString *s = arg;
        NSUInteger eq = [s rangeOfString:@"="].location;
        if (maskNext) s = @"<masked>";
        else if (eq != NSNotFound && [secret containsObject:[s substringToIndex:eq]]) s = [[s substringToIndex:eq + 1] stringByAppendingString:@"<masked>"];
        else if (group.length) s = [s stringByReplacingOccurrencesOfString:group withString:@"<AppGroup>"];
        maskNext = [secret containsObject:arg];
        [out addObject:[s rangeOfString:@" "].location == NSNotFound ? s : [NSString stringWithFormat:@"\"%@\"", s]];
    }
    return ShackMaskSecrets([out componentsJoinedByString:@" "]);
}

// Documents/Logs/heroic-tools.log: every store tool call's command line, output and exit status. Heroic keeps a tool's
// output only in its per-game logs inside the App Group, which cannot be read from the Mac, so a stalled download left no
// trace there. Fed from the pumps that already read the calls' pipes: whole lines, so a secret is never cut between two
// writes and masked only in part, with a marker line whenever the output switches to another call or stream (calls run
// at once). Past 4 MB it moves to heroic-tools.log.1, replacing the one before.
@interface ShackToolLog : NSObject
- (instancetype)initWithPath:(NSString *)path;
@property (readonly) NSString *path;
- (void)beginCall:(NSNumber *)callID tool:(NSString *)tool args:(NSArray<NSString *> *)args group:(nullable NSString *)group;
// source is "#<id> <tool> stdout" or "... stderr".
- (void)append:(const uint8_t *)bytes length:(NSUInteger)n source:(NSString *)source;
- (void)endCall:(NSNumber *)callID tool:(NSString *)tool status:(int)status;
@end

@implementation ShackToolLog {
    pthread_mutex_t _lock;
    int _fd;
    off_t _size;
    BOOL _midLine;   // the last write did not end a line: a long line written in pieces
    NSString *_lastSource;
    NSMutableDictionary<NSString *, NSMutableData *> *_partial;   // a source's bytes after its last newline
    NSMutableDictionary<NSNumber *, NSDate *> *_started;
}

static const off_t kToolLogMax = 4 << 20;
static const NSUInteger kToolLogLongestLine = 1 << 16;   // a line longer than this is written in pieces

- (instancetype)initWithPath:(NSString *)path {
    if (!(self = [super init])) return nil;
    _path = path.copy;
    _fd = -1;
    pthread_mutex_init(&_lock, NULL);
    _partial = [NSMutableDictionary dictionary];
    _started = [NSMutableDictionary dictionary];
    return self;
}

// Under _lock.
- (void)write:(NSString *)text {
    if (_fd < 0) {
        [NSFileManager.defaultManager createDirectoryAtPath:_path.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
        _fd = open(_path.fileSystemRepresentation, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, 0644);
        if (_fd < 0) return;
        struct stat st;
        _size = fstat(_fd, &st) ? 0 : st.st_size;
    }
    NSData *data = [text dataUsingEncoding:NSUTF8StringEncoding];
    if (data.length) _midLine = ((const uint8_t *)data.bytes)[data.length - 1] != '\n';
    const uint8_t *p = data.bytes;
    for (NSUInteger left = data.length; left;) {
        ssize_t n = write(_fd, p, left);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) break;
        p += n;
        left -= (NSUInteger)n;
        _size += n;
    }
    if (_size > kToolLogMax) {
        close(_fd);
        _fd = -1;
        rename(_path.fileSystemRepresentation, [_path stringByAppendingString:@".1"].fileSystemRepresentation);
    }
}

// Under _lock.
- (void)emit:(NSData *)bytes source:(NSString *)source {
    if (![source isEqual:_lastSource]) [self write:[NSString stringWithFormat:@"%@--- %@\n", _midLine ? @"\n" : @"", source]];
    _lastSource = source;
    [self write:ShackMaskSecrets(Text(bytes.bytes, bytes.length))];
}

- (void)beginCall:(NSNumber *)callID tool:(NSString *)tool args:(NSArray<NSString *> *)args group:(nullable NSString *)group {
    NSDate *now = NSDate.date;
    NSString *stamp = [NSISO8601DateFormatter stringFromDate:now timeZone:NSTimeZone.localTimeZone
                                               formatOptions:NSISO8601DateFormatWithInternetDateTime & ~NSISO8601DateFormatWithTimeZone];
    pthread_mutex_lock(&_lock);
    _started[callID] = now;
    [self write:[NSString stringWithFormat:@"%@=== #%@ %@ %@ (started %@)\n", _midLine ? @"\n" : @"", callID, tool, LogArgs(args, group), stamp]];
    _lastSource = [NSString stringWithFormat:@"#%@ %@ stdout", callID, tool];
    pthread_mutex_unlock(&_lock);
}

- (void)append:(const uint8_t *)bytes length:(NSUInteger)n source:(NSString *)source {
    pthread_mutex_lock(&_lock);
    NSMutableData *partial = _partial[source] ?: (_partial[source] = [NSMutableData data]);
    [partial appendBytes:bytes length:n];
    const uint8_t *start = partial.bytes;
    NSUInteger whole = partial.length;
    while (whole && start[whole - 1] != '\n') whole--;   // up to the last newline
    if (!whole && partial.length > kToolLogLongestLine) whole = WholeUTF8(start, partial.length);
    if (whole) {
        [self emit:[partial subdataWithRange:NSMakeRange(0, whole)] source:source];
        [partial replaceBytesInRange:NSMakeRange(0, whole) withBytes:NULL length:0];
    }
    pthread_mutex_unlock(&_lock);
}

- (void)endCall:(NSNumber *)callID tool:(NSString *)tool status:(int)status {
    pthread_mutex_lock(&_lock);
    for (NSString *stream in @[@"stdout", @"stderr"]) {
        NSString *source = [NSString stringWithFormat:@"#%@ %@ %@", callID, tool, stream];
        NSMutableData *rest = _partial[source];
        if (rest.length) {
            [rest appendBytes:"\n" length:1];
            [self emit:rest source:source];
        }
        [_partial removeObjectForKey:source];
    }
    NSDate *started = _started[callID];
    [_started removeObjectForKey:callID];
    [self write:[NSString stringWithFormat:@"%@=== #%@ %@ exit %d after %.1f s\n", _midLine ? @"\n" : @"", callID, tool, status, started ? -started.timeIntervalSinceNow : 0]];
    _lastSource = nil;
    pthread_mutex_unlock(&_lock);
}
@end

// A store tool call's state, under @synchronized of its session.
@interface ShackHeroicCall : NSObject {
@public
    BOOL game;      // it started a game (setGame:forCall:)
    BOOL killed;    // Heroic sent kill
    BOOL running;   // its runTool has begun
    BOOL done;      // its runTool has returned
}
@end
@implementation ShackHeroicCall
@end

// One start's channel. The host's end is never closed, only shut down: a writer may be blocked on it in another thread,
// and a closed number can be reused by the next open. One fd for the process's life (Node runs once).
@interface ShackHeroicSession : NSObject {
@public
    int fd;
    pthread_mutex_t writeLock;   // one line at a time, whole
    BOOL closed;                 // under writeLock
    NSMutableDictionary<NSNumber *, ShackHeroicCall *> *calls;   // store tool calls by id, until their exit
    NSMutableDictionary<NSNumber *, NSArray *> *replies;  // protocol requests waiting for Node: id -> @[reply, URL]
    int64_t lastProtocolID;
    dispatch_semaphore_t nodeGone;
    atomic_int nodeStatus;
    atomic_bool ended;   // onEnded fired
    atomic_int alive;    // Node and the channel: running ends when both are gone
}
@end
@implementation ShackHeroicSession
@end

@implementation ShackHeroic {
    atomic_bool _running;
    atomic_bool _everStarted;
    ShackHeroicSession *_session;   // under @synchronized(self)
    NSString *_kit, *_home;
    BOOL _pageLoadPending;          // under @synchronized(self)
    void (^_onPageLoad)(void);
    dispatch_queue_t _pageQueue;    // the page's messages to Node, in order and off the main thread
    ShackToolLog *_toolLog;         // under @synchronized(self); follows toolLogPath
    atomic_bool _gameOut;           // a game Heroic started is in MacShack Play (gameStart:)
}

+ (instancetype)shared {
    static ShackHeroic *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [ShackHeroic new]; });
    return shared;
}

- (instancetype)init {
    if (!(self = [super init])) return nil;
    _pageQueue = dispatch_queue_create("heroic-page", DISPATCH_QUEUE_SERIAL);
    _toolLogPath = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES)[0] stringByAppendingPathComponent:@"Logs/heroic-tools.log"];
    _steamRunning = ^{ return ShackSteamClientStarted(); };
    _startNode = ^BOOL(NSArray<NSString *> *args, NSDictionary<NSString *, NSString *> *env, void (^ended)(int), NSError **error) {
        NSString *library = NSSearchPathForDirectoriesInDomains(NSLibraryDirectory, NSUserDomainMask, YES)[0];
        return ShackNodeStart([library stringByAppendingPathComponent:@"Guests/Node/node"], args, env, ended, error);
    };
    __weak ShackHeroic *weakSelf = self;
    _runTool = ^int(NSString *tool, NSArray<NSString *> *argv, NSDictionary<NSString *, NSString *> *env, int outFd, int errFd, int64_t callID) {
        ShackHeroic *me = weakSelf;
        NSString *kit, *home;
        @synchronized(me) { kit = me->_kit; home = me->_home; }
        // Started at the first tool call, not with Node: Heroic can open without Python, and a kit missing it says so
        // in that call's output. Later calls return at once.
        NSError *e = nil;
        if (!ShackPythonStart(home, @[[kit stringByAppendingPathComponent:@"python"]], &e)) {
            dprintf(errFd, "MacShack: %s\n", e.localizedDescription.UTF8String);
            return 1;
        }
        return ShackPythonRun(tool, argv, env, outFd, errFd, callID);
    };
    _cancelTool = ^(int64_t callID) { ShackPythonCancel(callID); };
    _startGame = ^int(NSDictionary *request, void (^ended)(int)) { return ShackHeroicPlayGame(request, ended); };
    _quitGame = ^{ ShackPlayRequestQuit(); };
    return self;
}

- (ShackToolLog *)toolLog {
    @synchronized(self) {
        if (![_toolLog.path isEqual:self.toolLogPath]) _toolLog = [[ShackToolLog alloc] initWithPath:self.toolLogPath];
        return _toolLog;
    }
}

- (BOOL)isRunning { return _running; }
- (BOOL)everStarted { return _everStarted; }

// The shared home, as MacShack Play's games have it (ShackHome.h); without an App Group, Library/Caches, which is
// writable where the container's root is not.
- (NSString *)home {
    NSString *group = ShackHomeGroup();
    return group ? [group stringByAppendingPathComponent:@"Home"] : [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Caches"];
}

- (ShackHeroicSession *)session {
    @synchronized(self) { return _session; }
}

#pragma mark Start and end

- (BOOL)startWithKit:(NSString *)kitDir error:(NSError **)error {
    // Claimed before Steam is checked, as Steam's start claims before it checks Heroic (ShackLoader.m): of two starts at
    // once, at least one sees the other.
    if (atomic_exchange(&_running, YES)) { if (error) *error = err(@"Heroic is already running."); return NO; }
    if (_everStarted) { _running = NO; if (error) *error = err(@"Heroic already ran; MacShack must restart to run it again."); return NO; }
    if (self.steamRunning()) { _running = NO; if (error) *error = err(@"Quit Steam first"); return NO; }
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *home = self.home;
    NSString *backend = [kitDir stringByAppendingPathComponent:@"backend"];
    NSString *logs = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES)[0] stringByAppendingPathComponent:@"Logs"];
    [fm createDirectoryAtPath:home withIntermediateDirectories:YES attributes:nil error:nil];
    [fm createDirectoryAtPath:logs withIntermediateDirectories:YES attributes:nil error:nil];
    int fds[2];
    if (socketpair(AF_UNIX, SOCK_STREAM, 0, fds)) {
        _running = NO;
        if (error) *error = err([NSString stringWithFormat:@"No channel for Heroic: %s", strerror(errno)]);
        return NO;
    }
    // Bigger than the 8 KB default: the tools' output and Heroic's game lists cross as lines of megabytes.
    int size = 1 << 20, one = 1;
    for (int i = 0; i < 2; i++) {
        setsockopt(fds[i], SOL_SOCKET, SO_SNDBUF, &size, sizeof size);
        setsockopt(fds[i], SOL_SOCKET, SO_RCVBUF, &size, sizeof size);
    }
    // A write after Node's end gets EPIPE, not the signal that would end MacShack.
    setsockopt(fds[0], SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof one);
    if (chdir(backend.fileSystemRepresentation)) {
        close(fds[0]);
        close(fds[1]);
        _running = NO;
        if (error) *error = err([@"No Heroic backend in " stringByAppendingString:kitDir]);
        return NO;
    }
    ShackHeroicSession *s = [ShackHeroicSession new];
    s->fd = fds[0];
    pthread_mutex_init(&s->writeLock, NULL);
    s->calls = [NSMutableDictionary dictionary];
    s->replies = [NSMutableDictionary dictionary];
    s->nodeGone = dispatch_semaphore_create(0);
    s->alive = 2;
    @synchronized(self) {
        _session = s;
        _kit = kitDir.copy;
        _home = home;
        _pageLoadPending = NO;
    }
    ShackRedirectOutput([logs stringByAppendingPathComponent:@"heroic.log"]);
    NSMutableDictionary *env = [@{@"HOME": home, @"TMPDIR": NSTemporaryDirectory(), NodeChannelVariable: @(fds[1]).stringValue,
                          // MacShack Play's Wine, which Heroic is given as a path: the kit answers it (no Wine runs here).
                          NodePlayWineVariable: @"/macshack/play/wine"} mutableCopy];
    // The D3DMetal engine, made at Windows setup from the kit (WindowsKit.layOutD3DMetal), as Steam Play checks it
    // (ShackSteamPlay.m): only while it is there does Heroic offer MacShack Play (D3DMetal).
    NSString *group = ShackHomeGroup();
    if (group && [fm fileExistsAtPath:[group stringByAppendingPathComponent:@"Windows/engine-d3dm/MadeiraEngine.dylib"]])
        env[NodePlayD3DMVariable] = @"1";
    NSLog(@"[MacShack] Heroic: starting %@ (HOME %@)", backend, home);
    __weak ShackHeroic *weakSelf = self;
    NSError *e = nil;
    // From here Node may load, and it never unloads: Heroic and Steam are both done for this process.
    _everStarted = YES;
    // Set before Node, so before any tool call: the first gogdl launch may come before Python is even started, and the
    // hook reads the global unsynchronized (ShackPython.m).
    ShackPythonGameStarter = ^int(NSDictionary *request) {
        ShackHeroic *me = weakSelf;
        return me ? [me gameStart:request] : 127;
    };
    // ShackNodeStart adds --jitless itself.
    if (!self.startNode(@[[backend stringByAppendingPathComponent:@"main.js"], @"--console"], env, ^(int status) { [weakSelf node:s endedWith:status]; }, &e)) {
        // Node's end stays open: a Node that loads after all (a start that timed out) must not find its number reused.
        // It reads the end of the channel instead.
        shutdown(fds[0], SHUT_RDWR);
        s->ended = YES;   // and its end, if it comes, ends no session the host knows
        @synchronized(self) { _session = nil; }
        _running = NO;
        NSLog(@"[MacShack] Heroic did not start: %@", e.localizedDescription);
        if (error) *error = e ?: err(@"Node did not start.");
        return NO;
    }
    NSThread *reader = [[NSThread alloc] initWithBlock:^{ [weakSelf readChannel:s]; }];
    reader.name = @"heroic-channel";
    [reader start];
    return YES;
}

// Heroic's session is over for the host's screen; once per start.
- (void)endSession:(ShackHeroicSession *)s status:(int)status {
    if (atomic_exchange(&s->ended, YES)) return;
    NSLog(@"[MacShack] Heroic ended: %d", status);
    dispatch_async(dispatch_get_main_queue(), ^{
#if TARGET_OS_IOS
        ShackKeepScreenOn(NO, @"Heroic");
#endif
        void (^ended)(int) = self.onEnded;
        if (ended) ended(status);
    });
}

// Node and the channel each end once; Heroic runs until both have.
- (void)partGone:(ShackHeroicSession *)s {
    if (atomic_fetch_sub(&s->alive, 1) != 1) return;
    @synchronized(self) { if (_session == s) _session = nil; }
    _running = NO;
}

// Node's main returned or Node called exit (ShackNode.m parks its thread, so its end of the channel stays open): the
// host's end is shut down, which ends the reader and every write.
- (void)node:(ShackHeroicSession *)s endedWith:(int)status {
    s->nodeStatus = status;
    dispatch_semaphore_signal(s->nodeGone);
    shutdown(s->fd, SHUT_RDWR);
    [self endSession:s status:status];
    [self partGone:s];
}

- (void)channelClosed:(ShackHeroicSession *)s {
    shutdown(s->fd, SHUT_RDWR);   // wakes a writer blocked on a full channel
    pthread_mutex_lock(&s->writeLock);
    s->closed = YES;
    pthread_mutex_unlock(&s->writeLock);
    NSDictionary<NSNumber *, NSArray *> *replies;
    NSArray<NSNumber *> *calls;
    @synchronized(s) {
        replies = s->replies.copy;
        [s->replies removeAllObjects];
        calls = [s->calls keysOfEntriesPassingTest:^BOOL(NSNumber *key, ShackHeroicCall *call, BOOL *stop) {
            (void)key; (void)stop;
            return !call->game;
        }].allObjects;
    }
    for (NSArray *waiting in replies.allValues) [self reply:waiting status:503 headers:@{} body:NSData.data];
    // Their output has nowhere to go. A game a tool started plays on; its tool ends with it.
    for (NSNumber *callID in calls) [self killCall:callID session:s];
    // Node's own end usually follows at once, and its status is the session's.
    BOOL nodeEnded = !dispatch_semaphore_wait(s->nodeGone, dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC));
    if (!nodeEnded) NSLog(@"[MacShack] Heroic: the channel closed and Node runs on");
    [self endSession:s status:nodeEnded ? s->nodeStatus : -1];
    [self partGone:s];
}

#pragma mark The channel

// Writes one message as one line; NO once the channel is closed. Any thread; blocks while Node's side is full.
- (BOOL)send:(NSDictionary *)msg session:(ShackHeroicSession *)s {
    if (!s) return NO;
    if (![NSJSONSerialization isValidJSONObject:msg]) { NSLog(@"[MacShack] Heroic: not JSON, not sent: %@", msg[@"t"]); return NO; }
    NSMutableData *line = [NSJSONSerialization dataWithJSONObject:msg options:NSJSONWritingWithoutEscapingSlashes error:nil].mutableCopy;
    [line appendBytes:"\n" length:1];
    const uint8_t *p = line.bytes;
    size_t left = line.length;
    pthread_mutex_lock(&s->writeLock);
    BOOL ok = !s->closed;
    while (ok && left) {
        ssize_t n = write(s->fd, p, left);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) { ok = NO; break; }   // EPIPE: Node's end is gone, and the reader is seeing it close
        p += n;
        left -= (size_t)n;
    }
    pthread_mutex_unlock(&s->writeLock);
    return ok;
}

// Bytes are split into lines, and only whole lines decoded: a read can end anywhere, inside a line or a character,
// and a newline never falls inside a UTF-8 character. Only the new bytes are searched for a newline, so a line of
// megabytes read in pieces is not rescanned for each.
- (void)readChannel:(ShackHeroicSession *)s {
    NSMutableData *pending = [NSMutableData data];
    NSUInteger searched = 0;
    static const size_t kChunk = 1 << 16;
    uint8_t *buffer = malloc(kChunk);
    for (;;) {
        ssize_t n = read(s->fd, buffer, kChunk);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) break;
        [pending appendBytes:buffer length:(NSUInteger)n];
        const uint8_t *bytes = pending.bytes;
        NSUInteger start = 0;
        for (const uint8_t *nl; (nl = memchr(bytes + searched, '\n', pending.length - searched));) {
            NSUInteger end = (NSUInteger)(nl - bytes);
            @autoreleasepool {
                [self receiveLine:[NSData dataWithBytesNoCopy:(void *)(bytes + start) length:end - start freeWhenDone:NO] session:s];
            }
            start = searched = end + 1;
        }
        if (start) [pending replaceBytesInRange:NSMakeRange(0, start) withBytes:NULL length:0];
        searched = pending.length;
    }
    free(buffer);
    [self channelClosed:s];
}

- (void)receiveLine:(NSData *)line session:(ShackHeroicSession *)s {
    NSDictionary *msg = [NSJSONSerialization JSONObjectWithData:line options:0 error:nil];
    if (![msg isKindOfClass:NSDictionary.class] || ![msg[@"t"] isKindOfClass:NSString.class]) {
        if (line.length) NSLog(@"[MacShack] Heroic: not a message: %@", Text(line.bytes, MIN(line.length, (NSUInteger)200)));
        return;
    }
    NSString *t = msg[@"t"];
    if ([t isEqual:@"ipc-event"] || [t isEqual:@"ipc-result"]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            void (^toPage)(NSDictionary *) = self.toPage;
            if (toPage) toPage(msg);
        });
    } else if ([t isEqual:@"call"]) {
        // On its own thread: a call may wait for the user (a dialog), and the reader must go on.
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ [self answerCall:msg session:s]; });
    } else if ([t isEqual:@"spawn"]) {
        [self spawn:msg session:s];
    } else if ([t isEqual:@"kill"]) {
        [self kill:msg session:s];
    } else if ([t isEqual:@"response"]) {
        [self protocolResponse:msg session:s];
    } else {
        NSLog(@"[MacShack] Heroic: unknown message %@", t);
    }
}

#pragma mark The page and its schemes

- (void)fromPage:(NSDictionary *)message {
    NSString *t = message[@"t"];
    if (!([t isEqual:@"ipc-invoke"] || [t isEqual:@"ipc-send"])) { NSLog(@"[MacShack] Heroic: the page cannot send %@", t); return; }
    ShackHeroicSession *s = self.session;
    dispatch_async(_pageQueue, ^{ [self send:message session:s]; });
}

- (void)reply:(NSArray *)waiting status:(NSInteger)status headers:(NSDictionary<NSString *, NSString *> *)headers body:(NSData *)body {
    void (^reply)(NSHTTPURLResponse *, NSData *) = waiting[0];
    NSHTTPURLResponse *response = [[NSHTTPURLResponse alloc] initWithURL:waiting[1] statusCode:status HTTPVersion:@"HTTP/1.1" headerFields:headers];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ reply(response, body); });
}

- (void)protocolRequest:(NSURLRequest *)request reply:(void (^)(NSHTTPURLResponse *, NSData *))reply {
    NSURL *url = request.URL ?: [NSURL URLWithString:@"about:blank"];
    NSArray *waiting = @[[reply copy], url];
    ShackHeroicSession *s = self.session;
    NSNumber *requestID = nil;
    if (s) @synchronized(s) {
        requestID = @(++s->lastProtocolID);
        s->replies[requestID] = waiting;
    }
    NSDictionary *msg = @{@"t": @"protocol", @"id": requestID ?: @0, @"scheme": url.scheme ?: @"", @"url": url.absoluteString ?: @"",
                          @"method": request.HTTPMethod ?: @"GET", @"headers": request.allHTTPHeaderFields ?: @{}};
    // Off the caller's thread (the web view's main thread): a write waits while Node's side of the channel is full.
    dispatch_async(_pageQueue, ^{
        if (requestID && [self send:msg session:s]) return;
        // Not sent: answered here, unless the channel's close answered it first.
        BOOL mine = !s;
        if (s) @synchronized(s) {
            mine = s->replies[requestID] != nil;
            [s->replies removeObjectForKey:requestID];
        }
        if (mine) [self reply:waiting status:503 headers:@{} body:NSData.data];
    });
}

- (void)protocolResponse:(NSDictionary *)msg session:(ShackHeroicSession *)s {
    id requestID = msg[@"id"];
    NSArray *waiting;
    @synchronized(s) {
        waiting = [requestID isKindOfClass:NSNumber.class] ? s->replies[requestID] : nil;
        if (waiting) [s->replies removeObjectForKey:requestID];
    }
    if (!waiting) return;
    NSMutableDictionary<NSString *, NSString *> *headers = [NSMutableDictionary dictionary];
    NSDictionary *given = [msg[@"headers"] isKindOfClass:NSDictionary.class] ? msg[@"headers"] : @{};
    for (id name in given) if ([name isKindOfClass:NSString.class] && [given[name] isKindOfClass:NSString.class]) headers[name] = given[name];
    NSData *body = [msg[@"body"] isKindOfClass:NSString.class] ? [[NSData alloc] initWithBase64EncodedString:msg[@"body"] options:0] : nil;
    NSInteger status = [msg[@"status"] isKindOfClass:NSNumber.class] ? [msg[@"status"] integerValue] : 502;
    [self reply:waiting status:status headers:headers body:body ?: NSData.data];
}

#pragma mark Host calls

- (void)answerCall:(NSDictionary *)msg session:(ShackHeroicSession *)s {
    id callID = msg[@"id"], method = msg[@"method"];
    NSDictionary *params = [msg[@"params"] isKindOfClass:NSDictionary.class] ? msg[@"params"] : @{};
    id value = nil;
    if (![method isKindOfClass:NSString.class]) value = err(@"a host call needs a method");
    id (^hostCall)(NSString *, NSDictionary *) = self.hostCall;
    if (!value && hostCall) value = hostCall(method, params);
    if (!value) value = [self defaultCall:method params:params];
    if (!value) value = NSNull.null;
    if (![value isKindOfClass:NSError.class] && ![NSJSONSerialization isValidJSONObject:@[value]])
        value = err([NSString stringWithFormat:@"the answer to %@ is not JSON", method]);
    if ([value isKindOfClass:NSError.class])
        [self send:@{@"t": @"result", @"id": callID ?: NSNull.null, @"ok": @NO, @"error": [value localizedDescription] ?: @"failed"} session:s];
    else
        [self send:@{@"t": @"result", @"id": callID ?: NSNull.null, @"ok": @YES, @"value": value} session:s];
}

static NSDictionary *KeychainQuery(NSString *key) {
    return @{(id)kSecClass: (id)kSecClassGenericPassword, (id)kSecAttrService: @"MacShack Heroic", (id)kSecAttrAccount: key};
}

static id KeychainGet(id key) {
    if (![key isKindOfClass:NSString.class]) return err(@"keychain.get needs a key");
    NSMutableDictionary *query = KeychainQuery(key).mutableCopy;
    query[(id)kSecReturnData] = @YES;
    query[(id)kSecMatchLimit] = (id)kSecMatchLimitOne;
    CFTypeRef result = NULL;
    OSStatus status = SecItemCopyMatching((__bridge CFDictionaryRef)query, &result);
    if (status == errSecItemNotFound) return NSNull.null;
    if (status) return err([NSString stringWithFormat:@"Keychain error %d", (int)status]);
    NSData *data = CFBridgingRelease(result);
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: NSNull.null;
}

static id KeychainSet(id key, id value) {
    if (![key isKindOfClass:NSString.class] || ![value isKindOfClass:NSString.class]) return err(@"keychain.set needs a key and a string");
    NSData *data = [value dataUsingEncoding:NSUTF8StringEncoding];
    OSStatus status = SecItemUpdate((__bridge CFDictionaryRef)KeychainQuery(key), (__bridge CFDictionaryRef)@{(id)kSecValueData: data});
    if (status == errSecItemNotFound) {
        NSMutableDictionary *item = KeychainQuery(key).mutableCopy;
        item[(id)kSecValueData] = data;
        // The key that encrypts what Heroic seals here: it stays on this device and opens after the first unlock, so
        // Heroic can read its sign-ins while it runs in the background.
        item[(id)kSecAttrAccessible] = (id)kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly;
        status = SecItemAdd((__bridge CFDictionaryRef)item, NULL);
    }
    return status ? err([NSString stringWithFormat:@"Keychain error %d", (int)status]) : NSNull.null;
}

- (void)pageLoad {
    void (^fire)(void);
    @synchronized(self) {
        fire = _onPageLoad;
        if (!fire) _pageLoadPending = YES;
    }
    if (fire) dispatch_async(dispatch_get_main_queue(), fire);
}

- (void (^)(void))onPageLoad {
    @synchronized(self) { return _onPageLoad; }
}

- (void)setOnPageLoad:(void (^)(void))onPageLoad {
    void (^fire)(void) = nil;
    @synchronized(self) {
        _onPageLoad = [onPageLoad copy];
        if (_onPageLoad && _pageLoadPending) { fire = _onPageLoad; _pageLoadPending = NO; }
    }
    if (fire) dispatch_async(dispatch_get_main_queue(), fire);
}

// Answers for the calls hostCall leaves. Called on a background queue.
- (id)defaultCall:(NSString *)method params:(NSDictionary *)params {
    if ([method isEqual:@"keychain.get"]) return KeychainGet(params[@"key"]);
    if ([method isEqual:@"keychain.set"]) return KeychainSet(params[@"key"], params[@"value"]);
    if ([method isEqual:@"page.load"]) { [self pageLoad]; return NSNull.null; }
    // A game the kit started itself (a sideloaded .exe through Heroic's Wine, heroic-kit/shell/wine.ts): answered when
    // it ends. game.quit is the kill of that start.
    if ([method isEqual:@"game.start"]) return @{@"status": @([self gameStart:params])};
    if ([method isEqual:@"game.quit"]) { if (_gameOut) self.quitGame(); return NSNull.null; }
    // The kit's df (heroic-kit/shell/child_process), which Heroic's install dialog reads for the free space it shows.
    if ([method isEqual:@"disk.space"]) {
        NSDictionary *space = VolumeSpace(params[@"path"]);
        return space ?: err([NSString stringWithFormat:@"no volume for %@", params[@"path"]]);
    }
    if ([method isEqual:@"app.quit"]) {
        // The host closes Heroic's view; Node stays loaded (it cannot be unloaded, and runs once per process).
        ShackHeroicSession *s = self.session;
        if (s) [self endSession:s status:0];
        return NSNull.null;
    }
    if ([method isEqual:@"notify"]) { NSLog(@"[MacShack] Heroic: %@: %@", params[@"title"], params[@"body"]); return NSNull.null; }
    if ([method isEqual:@"dialog.message"]) {
        NSLog(@"[MacShack] Heroic dialog (answered with its first button): %@: %@", params[@"title"], params[@"message"]);
        return @{@"response": @0};
    }
    if ([method isEqual:@"dialog.open"]) return @{@"canceled": @YES, @"filePaths": @[]};
#if TARGET_OS_IOS
    if ([method isEqual:@"idle.block"]) {
        BOOL on = [params[@"on"] boolValue];
        dispatch_async(dispatch_get_main_queue(), ^{ ShackKeepScreenOn(on, @"Heroic"); });
        return NSNull.null;
    }
    if ([method isEqual:@"clipboard.write"]) {
        NSString *text = [params[@"text"] isKindOfClass:NSString.class] ? params[@"text"] : nil;
        if (!text) return err(@"clipboard.write needs text");
        dispatch_sync(dispatch_get_main_queue(), ^{ UIPasteboard.generalPasteboard.string = text; });
        return NSNull.null;
    }
    if ([method isEqual:@"clipboard.read"]) {
        __block NSString *text;
        dispatch_sync(dispatch_get_main_queue(), ^{ text = UIPasteboard.generalPasteboard.string; });
        return text ?: @"";
    }
    if ([method isEqual:@"screen.size"]) {
        __block CGSize size = CGSizeZero;
        dispatch_sync(dispatch_get_main_queue(), ^{
            for (UIScene *scene in UIApplication.sharedApplication.connectedScenes)
                if ([scene isKindOfClass:UIWindowScene.class]) { size = ((UIWindowScene *)scene).screen.bounds.size; break; }
        });
        // phone: an iPhone, where Heroic starts zoomed out (the kit's electron stand-in, setPhoneZoomDefault).
        BOOL phone = UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPhone;
        return @{@"width": @(size.width), @"height": @(size.height), @"phone": @(phone)};
    }
    if ([method isEqual:@"shell.openExternal"]) {
        NSURL *url = [params[@"url"] isKindOfClass:NSString.class] ? [NSURL URLWithString:params[@"url"]] : nil;
        if (!url.scheme) return err(@"shell.openExternal needs a URL");
        dispatch_async(dispatch_get_main_queue(), ^{ [UIApplication.sharedApplication openURL:url options:@{} completionHandler:nil]; });
        return NSNull.null;
    }
#endif
    return err([@"MacShack has no host call " stringByAppendingString:method]);
}

#pragma mark Store tools

- (void)setGame:(BOOL)running forCall:(int64_t)callID {
    ShackHeroicSession *s = self.session;
    if (s) @synchronized(s) {
        ShackHeroicCall *call = s->calls[@(callID)];
        if (call) call->game = running;
    }
}

#pragma mark Games

- (int)gameStart:(NSDictionary *)request {
    NSString *what = [request[@"exe"] isKindOfClass:NSString.class] ? request[@"exe"] : @"(no exe)";
    if (atomic_exchange(&_gameOut, YES)) {
        NSLog(@"[MacShack] Heroic: a game is already running in MacShack Play; %@ was not started", what);
        return 1;
    }
    NSNumber *call = [request[@"call"] isKindOfClass:NSNumber.class] ? request[@"call"] : nil;
    // A kill that came before the call was marked took the cancel path (killCall:), and none after it will come: the
    // game is not started. Marked and checked in one step, so a kill lands either before (seen here) or after (it quits).
    BOOL killed = NO;
    ShackHeroicSession *s = call ? self.session : nil;
    if (s) @synchronized(s) {
        ShackHeroicCall *c = s->calls[call];
        if (c) { c->game = YES; killed = c->killed; }
    }
    if (killed) {
        [self setGame:NO forCall:call.longLongValue];
        _gameOut = NO;
        NSLog(@"[MacShack] Heroic: %@ was not started: Heroic stopped it first", what);
        return 130;
    }
    dispatch_semaphore_t over = dispatch_semaphore_create(0);
    __block int status = 1;
    NSLog(@"[MacShack] Heroic starts %@ in MacShack Play (%@)", what, request[@"kind"]);
    int e = self.startGame(request, ^(int s) { status = s; dispatch_semaphore_signal(over); });
    if (!e) dispatch_semaphore_wait(over, DISPATCH_TIME_FOREVER);
    if (call) [self setGame:NO forCall:call.longLongValue];
    _gameOut = NO;
    if (e) { NSLog(@"[MacShack] Heroic: %@ did not start: %s", what, strerror(e)); return 1; }
    // Play's own one-at-a-time answer (a Local Games game still out), and its end without a status (-1).
    if (status == EAGAIN) { NSLog(@"[MacShack] Heroic: MacShack Play is busy with another game; %@ was not started", what); return 1; }
    NSLog(@"[MacShack] Heroic: %@ ended (%d)", what, status);
    return status < 0 ? 1 : status;
}

// One argument as Windows' CommandLineToArgvW reads it back: quoted when it holds a space, a tab or a quote, with a
// quote escaped and the backslashes before a quote (or the closing one) doubled.
static NSString *WindowsArgument(NSString *a) {
    if (a.length && [a rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@" \t\""]].location == NSNotFound) return a;
    NSMutableString *o = [NSMutableString stringWithString:@"\""];
    NSUInteger slashes = 0;
    for (NSUInteger i = 0; i < a.length; i++) {
        unichar c = [a characterAtIndex:i];
        if (c == '\\') { slashes++; [o appendString:@"\\"]; continue; }
        if (c == '"') { for (NSUInteger k = 0; k <= slashes; k++) [o appendString:@"\\"]; }
        slashes = 0;
        [o appendFormat:@"%C", c];
    }
    for (NSUInteger k = 0; k < slashes; k++) [o appendString:@"\\"];
    [o appendString:@"\""];
    return o;
}

static BOOL HasGOGInfo(NSString *folder) {
    for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:folder error:nil])
        if ([name hasPrefix:@"goggame-"] && [name hasSuffix:@".info"]) return YES;
    return NO;
}

static BOOL Inside(NSString *path, NSString *folder) { return [path hasPrefix:[folder stringByAppendingString:@"/"]]; }

+ (NSDictionary<NSString *, NSString *> *)playQueryForRequest:(NSDictionary *)request {
    NSString *exe = [request[@"exe"] isKindOfClass:NSString.class] ? [request[@"exe"] stringByStandardizingPath] : nil;
    NSDictionary *env = [request[@"env"] isKindOfClass:NSDictionary.class] ? request[@"env"] : @{};
    NSString *prefix = [request[@"prefix"] isKindOfClass:NSString.class] ? request[@"prefix"]
                     : [env[@"WINEPREFIX"] isKindOfClass:NSString.class] ? env[@"WINEPREFIX"] : nil;
    if (![exe hasPrefix:@"/"] || ![prefix hasPrefix:@"/"]) return nil;
    NSString *cwd = [request[@"cwd"] isKindOfClass:NSString.class] && [request[@"cwd"] hasPrefix:@"/"] ? [request[@"cwd"] stringByStandardizingPath] : nil;
    NSString *compat = prefix.stringByStandardizingPath.stringByDeletingLastPathComponent;
    // The game's folder, linked whole into the prefix, even when the game starts in a folder below it, so its paths up
    // from there (..\Data) are still the game's: legendary's install folder for an Epic game (the request's root, from
    // its installed.json), else GOG's install root (its goggame-<id>.info).
    NSString *root = [request[@"root"] isKindOfClass:NSString.class] && [request[@"root"] hasPrefix:@"/"] ? [request[@"root"] stringByStandardizingPath] : nil;
    NSString *install = root && Inside(exe, root) ? root : nil;
    NSString *folder = exe.stringByDeletingLastPathComponent;
    for (int up = 0; !install && up < 8 && folder.length > 1; up++, folder = folder.stringByDeletingLastPathComponent)
        if (HasGOGInfo(folder)) { install = folder; break; }
    if (!install) install = cwd && Inside(exe, cwd) ? cwd : exe.stringByDeletingLastPathComponent;
    NSMutableDictionary<NSString *, NSString *> *query = [@{@"exe": exe, @"install": install, @"compat": compat} mutableCopy];
    if (cwd && Inside(cwd, install)) query[@"workdir"] = cwd;
    NSMutableArray<NSString *> *args = [NSMutableArray array];
    for (id a in [request[@"args"] isKindOfClass:NSArray.class] ? request[@"args"] : @[])
        if ([a isKindOfClass:NSString.class]) [args addObject:WindowsArgument(a)];
    if (args.count) query[@"args"] = [args componentsJoinedByString:@" "];
    // The game's own settings from Heroic's Wrapper & environment (and Show FPS): MacShack's, the engine's and the
    // translator's variables, as a Steam game's launch options carry them (ShackSteamClient.m's startWindowsProgram).
    NSRegularExpression *option = [NSRegularExpression regularExpressionWithPattern:@"^(?:(?:MACSHACK|MADEIRA|DXMT|FEX|MTL)_[A-Za-z0-9_]*|WINEDEBUG)$" options:0 error:nil];
    NSMutableArray<NSString *> *options = [NSMutableArray array];
    for (NSString *key in [env.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        NSString *value = env[key];
        if (![key isKindOfClass:NSString.class] || ![value isKindOfClass:NSString.class]) continue;
        if (![option firstMatchInString:key options:0 range:NSMakeRange(0, key.length)] ||
            [key isEqualToString:NodeChannelVariable] || [key isEqualToString:NodePlayWineVariable] || [key isEqualToString:NodePlayD3DMVariable] ||
            [key isEqualToString:ToolHomeFreeVariable]) continue;
        if ([value rangeOfCharacterFromSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].location != NSNotFound) continue;   // tokens are space-separated
        [options addObject:[NSString stringWithFormat:@"%@=%@", key, value]];
    }
    if (options.count) query[@"options"] = [options componentsJoinedByString:@" "];
    if ([env[@"MTL_HUD_ENABLED"] isEqual:@"1"]) query[@"hud"] = @"1";
    // The game's Wine in Heroic: MacShack Play (D3DMetal) asks for Play's D3DMetal engine, as a Steam game's tool does
    // (ShackSteamClient.m); anything else is Play's default engine.
    query[@"engine"] = [request[@"engine"] isEqual:@"d3dm"] ? @"d3dm" : @"";
    // Steps Heroic ran through Wine before the game (its GOG setup: redistributables, the game's own installer steps):
    // queued, and Play runs the ones not yet tried. A step Play tried is kept with "done": false when it failed.
    NSString *setup = [compat stringByAppendingPathComponent:@"macshack-setup.json"];
    NSData *data = [NSData dataWithContentsOfFile:setup];
    NSArray *steps = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    if ([steps isKindOfClass:NSArray.class])
        for (NSDictionary *step in steps)
            if ([step isKindOfClass:NSDictionary.class] && !step[@"done"]) { query[@"setup"] = setup; break; }
    // What nile sets for an Amazon game goes in a file, not the options or the URL: the values may hold spaces and the
    // account's name. Play reads it and removes it; a game without these leaves no file from an earlier start.
    NSMutableDictionary<NSString *, NSString *> *amazon = [NSMutableDictionary dictionary];
    for (NSString *key in @[@"FUEL_DIR", @"AMAZON_GAMES_SDK_PATH", @"AMAZON_GAMES_FUEL_ENTITLEMENT_ID",
                            @"AMAZON_GAMES_FUEL_PRODUCT_SKU", @"AMAZON_GAMES_FUEL_DISPLAY_NAME"])
        if ([env[key] isKindOfClass:NSString.class]) amazon[key] = env[key];
    NSString *amazonFile = [compat stringByAppendingPathComponent:@"macshack-amazon.json"];
    NSData *amazonData = amazon.count ? [NSJSONSerialization dataWithJSONObject:amazon options:0 error:nil] : nil;
    if (amazonData && [amazonData writeToFile:amazonFile options:NSDataWritingAtomic error:nil] &&
        [NSFileManager.defaultManager setAttributes:@{NSFilePosixPermissions: @0600} ofItemAtPath:amazonFile error:nil])
        query[@"amazon"] = amazonFile;
    else {
        [NSFileManager.defaultManager removeItemAtPath:amazonFile error:nil];
        if (amazonData) NSLog(@"[MacShack] Amazon settings not handed to Play (file not written)");
    }
    return query;
}

// Sends one pipe's output as stdout or stderr messages until the tool's end closes it. A message ends on a whole
// character; once the channel is gone the pipe is still drained, so the tool never blocks on a full one.
- (void)pump:(int)fd stream:(NSString *)stream callID:(NSNumber *)callID tool:(NSString *)tool log:(ShackToolLog *)log
     session:(ShackHeroicSession *)s group:(dispatch_group_t)group {
    NSString *source = [NSString stringWithFormat:@"#%@ %@ %@", callID, tool, stream];
    dispatch_group_async(group, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        static const size_t kChunk = 1 << 16;
        uint8_t *buffer = malloc(kChunk);
        NSMutableData *carry = [NSMutableData data];
        BOOL sending = YES;
        for (;;) {
            ssize_t n = read(fd, buffer, kChunk);
            if (n < 0 && errno == EINTR) continue;
            if (n <= 0) break;
            [log append:buffer length:(NSUInteger)n source:source];   // even once the channel is gone: the log is for that too
            if (!sending) continue;
            [carry appendBytes:buffer length:(NSUInteger)n];
            NSUInteger whole = WholeUTF8(carry.bytes, carry.length);
            if (!whole) continue;
            @autoreleasepool {
                sending = [self send:@{@"t": stream, @"id": callID, @"data": Text(carry.bytes, whole)} session:s];
            }
            [carry replaceBytesInRange:NSMakeRange(0, whole) withBytes:NULL length:0];
        }
        if (sending && carry.length) [self send:@{@"t": stream, @"id": callID, @"data": Text(carry.bytes, carry.length)} session:s];
        free(buffer);
    });
}

- (void)spawn:(NSDictionary *)msg session:(ShackHeroicSession *)s {
    NSNumber *callID = msg[@"id"];
    if (![callID isKindOfClass:NSNumber.class]) { NSLog(@"[MacShack] Heroic: a spawn without an id"); return; }
    NSString *bin = msg[@"bin"];
    if (!([bin isEqual:@"gogdl"] || [bin isEqual:@"legendary"] || [bin isEqual:@"nile"])) {
        [self send:@{@"t": @"stderr", @"id": callID, @"data": [NSString stringWithFormat:@"MacShack runs gogdl, legendary and nile, not %@\n", bin]} session:s];
        [self send:@{@"t": @"exit", @"id": callID, @"code": @127} session:s];
        return;
    }
    NSArray<NSString *> *args = Strings(msg[@"args"]);
    // Heroic's env over Node's (strings only), with the shared home. cwd is not passed: ShackPythonRun has none, so a
    // call starts in Node's working folder; Heroic gives the tool's own folder there, which the tools do not read.
    NSMutableDictionary<NSString *, NSString *> *env = [NSMutableDictionary dictionary];
    NSDictionary *given = [msg[@"env"] isKindOfClass:NSDictionary.class] ? msg[@"env"] : @{};
    for (id name in given) if ([name isKindOfClass:NSString.class] && [given[name] isKindOfClass:NSString.class]) env[name] = given[name];
    @synchronized(self) { if (!env[@"HOME"] && _home) env[@"HOME"] = _home; }
    [env removeObjectForKey:ToolHomeFreeVariable];   // only the host's own figure, set as the call begins
    int pipes[2][2];
    if (pipe(pipes[0])) pipes[0][0] = -1;
    if (pipes[0][0] >= 0 && pipe(pipes[1])) { close(pipes[0][0]); close(pipes[0][1]); pipes[0][0] = -1; }
    if (pipes[0][0] < 0) {
        [self send:@{@"t": @"stderr", @"id": callID, @"data": [NSString stringWithFormat:@"MacShack: no pipe: %s\n", strerror(errno)]} session:s];
        [self send:@{@"t": @"exit", @"id": callID, @"code": @1} session:s];
        return;
    }
    int outRead = pipes[0][0], outWrite = pipes[0][1], errRead = pipes[1][0], errWrite = pipes[1][1];
    ShackHeroicCall *call = [ShackHeroicCall new];
    @synchronized(s) { s->calls[callID] = call; }
    int (^runTool)(NSString *, NSArray<NSString *> *, NSDictionary<NSString *, NSString *> *, int, int, int64_t) = self.runTool;
    ShackToolLog *log = self.toolLog;
    NSThread *thread = [[NSThread alloc] initWithBlock:^{
        [log beginCall:callID tool:bin args:args group:ShackHomeGroup()];
        dispatch_group_t readers = dispatch_group_create();
        [self pump:outRead stream:@"stdout" callID:callID tool:bin log:log session:s group:readers];
        [self pump:errRead stream:@"stderr" callID:callID tool:bin log:log session:s group:readers];
        // Killed before it began: it never runs, and exits as a cancelled run does, with no output.
        BOOL killed;
        @synchronized(s) {
            killed = call->killed;
            call->running = !killed;
        }
        // On this thread, not the channel's reader: the important figure can take a moment to compute. Fresh for each
        // call, as gogdl checks the space when its download begins.
        if (!killed) env[ToolHomeFreeVariable] = [VolumeSpace(env[@"HOME"])[@"free"] stringValue];
        int status = killed ? 130 : runTool(bin, args, env, outWrite, errWrite, callID.longLongValue);
        @synchronized(s) { call->done = YES; }
        // The ended call writes no more (macshack_run), so the readers reach the end of what it wrote, and the exit
        // goes after all of it.
        close(outWrite);
        close(errWrite);
        dispatch_group_wait(readers, DISPATCH_TIME_FOREVER);
        close(outRead);
        close(errRead);
        @synchronized(s) { [s->calls removeObjectForKey:callID]; }
        [log endCall:callID tool:bin status:status];
        [self send:@{@"t": @"exit", @"id": callID, @"code": @(status)} session:s];
    }];
    thread.name = [@"heroic-" stringByAppendingString:bin];
    thread.stackSize = 8 << 20;   // Python runs the tool on this thread, as on a main thread
    [thread start];
}

- (void)kill:(NSDictionary *)msg session:(ShackHeroicSession *)s {
    if ([msg[@"id"] isKindOfClass:NSNumber.class]) [self killCall:msg[@"id"] session:s];
}

// A game's call quits the game. A tool not yet begun never begins (its thread sees killed). A running tool is
// cancelled, again every 100 ms until its run returns: ShackPythonCancel acts only on a call Python has registered,
// which a cold interpreter start (the first call) delays by seconds, and a cancel in that window would be lost.
// Cancelling again is harmless (macshack_run's cancel sets a flag, and runs the tool's handler once).
- (void)killCall:(NSNumber *)callID session:(ShackHeroicSession *)s {
    ShackHeroicCall *call;
    BOOL first, game, running;
    @synchronized(s) {
        call = s->calls[callID];
        if (!call) return;   // ended already
        first = !call->killed;
        call->killed = YES;
        game = call->game;
        running = call->running;
    }
    if (game) { self.quitGame(); return; }
    if (!first || !running) return;
    // Off the reader: a cancel waits for Python's lock.
    void (^cancel)(int64_t) = self.cancelTool;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        for (;;) {
            @synchronized(s) { if (call->done) return; }
            cancel(callID.longLongValue);
            usleep(100000);
        }
    });
}
@end
