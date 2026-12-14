#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
// CPython embedded in MacShack: python.org's iOS framework (prep/python/fetch_python.sh), its standard library in the
// app's python folder. It runs Heroic's store tools (gogdl now) in this process through the kit's macshack_run.py, which
// lets several tool commands run at once on their own threads.

// Starts the interpreter once (isolated configuration; paths go first in sys.path, where macshack_run.py must be), runs
// macshack_run.install() and installs host_start_game. home is every call's HOME unless its env names one: it is set
// in the call's own environment, not the process's, which the Steam client and games set for themselves. Later calls
// return YES at once.
BOOL ShackPythonStart(NSString *home, NSArray<NSString *> *paths, NSError **error);
// Runs one tool command (macshack_run.run): tool is "gogdl" (later "legendary", "nile") or "module:function", argv
// its arguments. Blocks until the command ends and returns its exit status (130 when cancelled, 1 when it failed to
// load or raised); output goes to outFd and errFd, which stay open. Call on a background thread; calls may overlap.
// The GIL is held only while Python runs, and Python lets it go while a command waits on I/O.
// gogdl's logging.basicConfig is process-wide: the first gogdl command's log level holds for every later one.
int ShackPythonRun(NSString *tool, NSArray<NSString *> *argv, NSDictionary<NSString *, NSString *> *env, int outFd, int errFd,
                   int64_t callID);
// Stops a running call as Ctrl-C stops the tool; its ShackPythonRun then returns 130. Unknown ids are ignored.
void ShackPythonCancel(int64_t callID);
// macshack_run.host_start_game: starts a game for a tool and returns its exit status, blocking (the GIL is let go
// meanwhile). The request has kind ("windows" or "mac"), exe, args, env, cwd and prefix. nil: the tool gets 127.
extern int (^_Nullable ShackPythonGameStarter)(NSDictionary *request);
// --python-probe: copies Documents/HeroicProbe/python (prep/python/push_probe.sh assembles it; copied with devicectl)
// into Library/Application Support/MacShack/heroic-probe, starts Python with it (HOME: <App Group>/Home, else
// Library/Caches), runs `gogdl --version`, `legendary -V`, an AES-GCM check (macshack_probe_aes, on the app's own
// pycryptodomex) and a tool that raises SystemExit(2) at once, and writes
// "python probe ok gogdl <version> legendary <version> aes-gcm=ok exit2=2" (or what went wrong) to
// Documents/Logs/python-probe.txt. The tools' errors go to Documents/Logs/python.log. Call on a background queue.
void ShackPythonProbe(void);
NS_ASSUME_NONNULL_END
