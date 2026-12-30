#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

NS_ASSUME_NONNULL_BEGIN

// Properties > Compatibility in MacShack's Steam, NotProton's way (its dylib/feats/webpatch.c): Valve's macOS web UI
// hides the Compatibility page and carries no settings for a tool, so the script that holds the page is patched as
// Steam opens it. Nothing in Steam's folder changes. NotProton hooks open with DYLD_INTERPOSE in steam_osx and Steam
// Helper; here both are this process, behind MacShack's own open hooks (ShackHooks.m).

// `script` with the Compatibility page shown and MacShack Play's settings panel on it. `panel`: steam-compat-panel.js;
// `facts`: the JSON object the panel is called with (ShackSteamWebFacts). nil when the script is not the one with the
// page (*why nil), or when any piece of text searched for is not there exactly as many times as expected (*why says
// which): a script Valve changed is served as Valve wrote it, whole.
NSData *_Nullable ShackSteamWebPatch(NSData *script, NSString *panel, NSString *facts, NSString *_Nullable *_Nullable why);

// `script` with Steam's page for a running game made to work here (ShackSteamMenu.h): Resume brings the game to the front
// though it has none of Steam's overlay windows, and the page's link does not open it twice. nil as above.
NSData *_Nullable ShackSteamWebPatchGameMenu(NSData *script, NSString *_Nullable *_Nullable why);

// `script` with Steam's achievement events written to its console, for ShackSteamWebFollowAchievements. nil as above.
NSData *_Nullable ShackSteamWebPatchAchievements(NSData *script, NSString *_Nullable *_Nullable why);
// From now on: what that says in Steam's logs/webhelper_js.txt (`steamLog`), appended to `ours` and handed to `said`, on a
// queue of its own.
void ShackSteamWebFollowAchievements(NSString *steamLog, NSString *ours, void (^_Nullable said)(NSString *line));
// One such line, when it is Steam's toast and the player wants those in a game: left in `folder` as a file for MacShack Play's
// card (play/AchievementCards.swift), named by its time, and `notice` posted.
BOOL ShackSteamWebLeaveCard(NSString *line, NSURL *folder, NSString *notice);

// What only MacShack knows, for the panel: {"sizes": [{"data": "WxH", "label": ...}], "hz": the panel's maximum rate}.
// The sizes are this screen's shape (ShackPlayScreenAt): lighter, sharper, native.
NSString *ShackSteamWebFacts(CGSize screenPoints, CGFloat scale, NSInteger hz);

// The open hooks' question (ShackHooksSetOpenAnswer): a descriptor on the patched copy of `path` (an unlinked temporary
// file), or -1 for every path that is not a steamui script to patch. Answers -1 until ShackSteamWebInstall.
int ShackSteamWebOpen(const char *path);

// Main thread, at each Steam start: turns the open hooks' answer on. With Steam Play set up for this start, the
// Compatibility page too: reads the screen and loads the panel from MacShack's bundle.
void ShackSteamWebInstall(BOOL steamPlay);

NS_ASSUME_NONNULL_END
