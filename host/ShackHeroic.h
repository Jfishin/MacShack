#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
// Heroic Games Launcher in MacShack: its backend (the heroic-kit download's backend/main.js) on the in-process Node
// (ShackNode.h), talking to this host over one socketpair, and its store tools (gogdl, legendary, nile) on the embedded
// Python (ShackPython.h). The channel's messages are heroic-kit/README.md's table: JSON, one object per line.
// The Steam client and Heroic never share the process: both set the process's HOME and working folder, and Steam's
// hooks would also reach Node and Python.
@interface ShackHeroic : NSObject
+ (instancetype)shared;
// Starts Heroic's backend: HOME <App Group>/Home, TMPDIR, the working folder kitDir/backend, Node's output in
// Documents/Logs/heroic.log. Returns once Node's image is loaded. Refused while the Steam client runs ("Quit Steam
// first"), while Heroic runs, and once Heroic started before ("Heroic already ran"): Node runs once per process.
- (BOOL)startWithKit:(NSString *)kitDir error:(NSError **)error;
// Node's HOME: <App Group>/Home (Library/Caches without an App Group). Heroic's page reaches its electron-store files
// in HOME/Library/Application Support/heroic through the host (heroic-kit/README.md).
@property (readonly) NSString *home;
// From the start until Node ends (app.quit ends Heroic's session but Node stays loaded). Any thread.
@property (readonly, getter=isRunning) BOOL running;
// Set once a start gets as far as starting Node, and never cleared: Node stays loaded for the process's life, so neither
// Heroic again nor the Steam client may start until MacShack restarts (ShackLoader.m checks it). Any thread.
@property (readonly) BOOL everStarted;
// Node's ipc-event and ipc-result messages for the page, on the main queue, in order.
@property (copy, nullable) void (^toPage)(NSDictionary *message);
// The page's ipc-invoke and ipc-send messages to Node; anything else is dropped. Any thread.
- (void)fromPage:(NSDictionary *)message;
// A request for a scheme Heroic handles (heroic:, imagecache:), answered by Node's protocol handler. reply comes once,
// on a background queue; with status 503 when Node is not there to answer.
- (void)protocolRequest:(NSURLRequest *)request reply:(void (^)(NSHTTPURLResponse *response, NSData *body))reply;
// Heroic's session ended, once per start, on the main queue: Node ended (its status), Heroic called app.quit (0), or
// the channel closed and Node did not end within 2 s (-1). The host closes Heroic's view.
@property (copy, nullable) void (^onEnded)(int status);
// Node's page.load call (Heroic is ready for its page), on the main queue. A call that came while this was unset fires
// when it is set.
@property (copy, nullable) void (^onPageLoad)(void);
// Node's host calls (heroic-kit/README.md lists them), on a background queue: it may block, for a dialog's answer.
// Returns the value (NSNull for null), an NSError to fail the call, or nil to leave the call to the defaults:
// keychain.* (Keychain, service "MacShack Heroic"), idle.block, clipboard.*, screen.size, notify (logged),
// shell.openExternal, app.quit, page.load, dialog.message (the first button), dialog.open (canceled) and disk.space (a
// volume's size and its free space as Settings counts it). Unknown methods fail.
@property (copy, nullable) id _Nullable (^hostCall)(NSString *method, NSDictionary *params);
// Marks a store tool's call that started a game: a kill of that call quits the game in MacShack Play (quitGame) instead
// of cancelling the tool, which waits for the game to end. gameStart: marks it itself.
- (void)setGame:(BOOL)running forCall:(int64_t)callID;
// Starts a game Heroic launched in MacShack Play and returns its exit status once it ends, blocking. The request is
// macshack_run.host_start_game's (heroic-kit/python/macshack_subprocess.py), from a store tool through
// ShackPythonGameStarter, or the kit's game.start host call (a game the kit started itself, heroic-kit/shell/wine.ts):
// kind "windows" or "mac", exe, args, env, cwd, prefix, and call, the store tool call that started it (null for
// game.start). One game at a time: another while one is out gets 1 at once, and a line in the log. A call Heroic killed
// before its game was marked gets 130, and the game is not started. Not the main thread.
- (int)gameStart:(NSDictionary *)request;
// Play's `run` query for a Windows game's request (ShackPlay.h): exe; install, the game's folder, linked into its prefix
// (the folder above the exe that holds GOG's goggame-<id>.info, else cwd when the exe is under it, else the exe's own
// folder); workdir, cwd when it is inside install; compat, the prefix's parent (Heroic's Prefixes/<game>, whose pfx is
// the prefix); args, joined as a Windows command line; options, the env's MACSHACK_/MADEIRA_/DXMT_/FEX_/MTL_ variables
// and WINEDEBUG as KEY=VALUE tokens (play/PlayOptions.h); hud, with MTL_HUD_ENABLED=1 (Heroic's Show FPS on a Mac);
// setup, compat/macshack-setup.json while it has a step not done (heroic-kit/shell/wine.ts queues them, Play runs them
// before the game). nil: no absolute exe or no prefix.
+ (nullable NSDictionary<NSString *, NSString *> *)playQueryForRequest:(NSDictionary *)request;

// Where every store tool call's command line, output and exit status is appended, secrets masked: Documents/Logs/
// heroic-tools.log, which can be copied off the device (Heroic's own per-game logs stay in the App Group). Past 4 MB it
// moves to heroic-tools.log.1. Read when a call starts; the Mac check points it at a temporary file.
@property (copy) NSString *toolLogPath;

// What MacShack's own parts do, replaced by the Mac check (host/probe/test_heroic_channel.m).
// The Steam client started in this process (ShackSteamClientStarted).
@property (copy) BOOL (^steamRunning)(void);
// The prepared Node (Library/Guests/Node/node, from ShackNodePrepare) started with args and env (ShackNodeStart).
@property (copy) BOOL (^startNode)(NSArray<NSString *> *args, NSDictionary<NSString *, NSString *> *env, void (^ended)(int status),
                                   NSError **error);
// One store tool command, blocking (ShackPythonStart with kitDir/python, then ShackPythonRun).
@property (copy) int (^runTool)(NSString *tool, NSArray<NSString *> *argv, NSDictionary<NSString *, NSString *> *env, int outFd,
                                int errFd, int64_t callID);
// Stops a running tool command (ShackPythonCancel).
@property (copy) void (^cancelTool)(int64_t callID);
// Opens a game in MacShack Play (ShackHeroicPlayGame); `ended` gets its exit status. Returns 0, or an errno when the
// game did not start (ended is then never called).
@property (copy) int (^startGame)(NSDictionary *request, void (^ended)(int status));
// Asks the game in MacShack Play to quit (ShackPlayRequestQuit).
@property (copy) void (^quitGame)(void);
@end

// The game in MacShack Play (host/ShackHeroicPlay.m): a Windows game through Play's `run` with playQueryForRequest:'s
// query; a Mac game (its exe inside a .app) prepared as Local Games' are, with Play's launch note, through Play's `mac`.
// Returns 0 once Play is asked to open, or an errno (the reason is told with ShackGameNotStarted); `ended` gets the exit
// status, on the bridge's queue.
int ShackHeroicPlayGame(NSDictionary *request, void (^ended)(int status));
NS_ASSUME_NONNULL_END
