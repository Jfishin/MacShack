#import <Foundation/Foundation.h>
#include <stdint.h>

// Silent Steam: Valve's client signed in without its UI. Chromium (Steam Helper, some 400-650 MB of Steam) is never
// started; the client itself (sign-in, licenses, Steam Cloud, stats, the Steam API games use) runs as always, at some
// 70 MB on a Mac. A pinned game on the desktop starts this way. What Steam's UI does for a launch is done here: the
// launch is asked for with a steam:// URL, and its two routine questions (answered by the UI without showing anything)
// are answered. Any other question (a license agreement, a cloud conflict, launch choices) is left alone and
// reported, and so is a launch that stops moving without a word: MacShack then opens Steam with its UI, which shows it. Portable (iOS and the Mac prototype, prep/steam-onehost).
NS_ASSUME_NONNULL_BEGIN

// What is used inside steamui.dylib, as offsets from its Mach-O header: the wait for Chromium, and two of the named
// commands its UI drives the client with. Found by those names and the code around them, never by fixed addresses:
// Steam updates move them.
typedef struct { uint32_t function, controller; } ShackSteamCommand;   // function(controller, ...); its place in the app singleton
typedef struct {
    uint32_t waitStart, waitEnd;   // CSteamUISharedJSController's wait for Chromium (up to 120 s)
    uint32_t app;                  // the app singleton's getter
    ShackSteamCommand signIn;      // User.StartLogin()
    ShackSteamCommand goOn;        // Apps.ContinueGameAction(action id, response)
} ShackSteamUIPlaces;
// text: the start of an arm64 Mach-O (mapped file or loaded image). NO, with why, when any part is not found exactly.
BOOL ShackSteamUIFind(const void *image, ShackSteamUIPlaces *places, NSString *_Nullable *_Nullable why);
// The same for a file (thin or universal).
BOOL ShackSteamUIFindInFile(NSString *path, ShackSteamUIPlaces *places, NSString *_Nullable *_Nullable why);

typedef NS_ENUM(NSInteger, ShackSilentPhase) {
    ShackSilentStarting,    // Steam starts and signs in
    ShackSilentLaunching,   // Steam prepares the game (cloud saves, install scripts, updates)
    ShackSilentPlaying,     // the game runs
    ShackSilentIdle,        // it ended; Steam stays signed in, without its UI
    ShackSilentAsks,        // only Steam's own UI can go on: it asks something, or nothing moves; text says so
    ShackSilentFailed,      // the game (or signing in) did not work out; text says why
};

// One line of Steam's launch log ("GameAction [AppID 367520, ActionID 1] : LaunchApp waiting for user response to
// ShowEula """): what it means for the launch of a game.
typedef NS_ENUM(NSInteger, ShackSilentStepKind) { ShackSilentStepNone, ShackSilentStepTask, ShackSilentStepAnswer, ShackSilentStepAsks, ShackSilentStepDone, ShackSilentStepFailed };
typedef struct {
    ShackSilentStepKind kind;
    uint32_t app, action;
    uint32_t patience;   // seconds without another line until something Steam does not say must hold it up; 0: no limit
} ShackSilentStep;
// words: the answer to give (Answer), or what to tell the user (Task, Asks, Failed).
ShackSilentStep ShackSteamSilentStep(NSString *line, NSString *_Nullable *_Nullable words);

// Before steam_osx starts. steamUI: its steamui.dylib (the prepared copy); log: Steam's logs/connection_log.txt;
// perform runs a block on Steam's own main thread, openURL hands Steam a steam:// URL there. NO when this Steam build
// does not have the expected places: Steam must then start with its UI, as always.
BOOL ShackSteamSilentInstall(NSString *steamUI, NSString *log, void (^perform)(dispatch_block_t), void (^openURL)(NSString *),
                             NSString *_Nullable *_Nullable why);
void ShackSteamSilentForget(void);   // the player quits Steam: its launch is not followed any more, and nothing is reported
BOOL ShackSteamSilentActive(void);   // installed: the browser helper is refused
// Starts a game (once signed in; Steam may still be starting). One at a time. report runs on the main queue.
void ShackSteamSilentPlay(uint32_t app, void (^report)(ShackSilentPhase phase, NSString *_Nullable text));
// The game Steam started runs (YES) or ended (NO).
void ShackSteamSilentGame(BOOL running);
NS_ASSUME_NONNULL_END
