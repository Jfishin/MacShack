#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// The launch note (ShackGameLaunch.h) for a Mac game a store starts in MacShack Play: Steam's (ShackSteamClient.m's
// startSteamGame) and Heroic's (host/ShackHeroicPlay.m). Local Games writes its own (ShackPlayMac.m: argsFile, swap).

// A Mac game's arguments with MacShack's options taken out: Steam on a Mac hands a game's launch options
// (`MTL_HUD_ENABLED=1 SHACK_FPS=40`, no %command%) to it as arguments, and Heroic its launcher arguments, so
// MTL_HUD_ENABLED and SHACK_* tokens leave them and go over `environment` into *vars.
NSArray<NSString *> *ShackMacGameArguments(NSArray<NSString *> *arguments, NSDictionary<NSString *, NSString *> *environment,
                                           NSDictionary<NSString *, NSString *> *_Nullable *_Nonnull vars);

// The keys every store's Mac game has: app, code, logs (<group>/Logs), args, translate, requiresJIT (jit or translate),
// fpsCap, renderScale and displaySize (SHACK_FPS, SHACK_SCALE and SHACK_RES in vars, else the game tile's: frame cap,
// render scale, displaySize.<name>), metalHUD, swapMB 0, env (vars' SHACK_*: MacShack's own, ShackHID, ShackHooks...)
// and fixArgs (AutoConfig.known's arguments for the game, ShackAutoConfigKnownArgs). No Steam key: startSteamGame adds
// steam, steamPid and Steam's variables. `map` rewrites each argument and env value (Steam: its library paths into the
// shared home); nil leaves them.
NSMutableDictionary *ShackMacLaunchNote(NSString *app, NSString *code, NSString *group, NSArray<NSString *> *args,
                                        NSDictionary<NSString *, NSString *> *vars, BOOL translate, BOOL jit,
                                        NSString *(^_Nullable map)(NSString *value));

// Heroic's: host_start_game's request (args, env) through ShackMacGameArguments and ShackMacLaunchNote. *hud: the
// request asks for the Metal HUD (MTL_HUD_ENABLED=1, Heroic's Show FPS), which Play's query carries.
NSMutableDictionary *ShackHeroicMacLaunchNote(NSDictionary *request, NSString *app, NSString *code, NSString *group,
                                              BOOL translate, BOOL jit, BOOL *hud);

NS_ASSUME_NONNULL_END
