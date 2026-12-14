// Mac check of the launch note for Mac games a store starts in MacShack Play (host/ShackMacLaunchNote.m), shared by
// Steam's startSteamGame and Heroic: MacShack's options leave the arguments as variables; SHACK_FPS, SHACK_SCALE and
// SHACK_RES override the tile's frame cap, render scale and size, which stand otherwise; SHACK_* variables go in env;
// AutoConfig.known's fix is fixArgs; no Steam key or variable. Heroic's note, from host_start_game's request, has all of
// it, and the Metal HUD when Show FPS set MTL_HUD_ENABLED=1.
//   clang -fobjc-arc -Ihost host/ShackMacLaunchNote.m host/probe/test_mac_launch_note.m -framework Foundation -o /tmp/t && /tmp/t
// expect `mac launch note ok`.
#import "ShackMacLaunchNote.h"

// What ShackMacLaunchNote.m reaches of the iOS host (ShackLoader.h, AutoConfig.swift).
int ShackGameFrameCap(NSString *name, BOOL translate) { return [name isEqual:@"DREDGE"] ? (translate ? 30 : 45) : 60; }
double ShackGameRenderScale(NSString *name, BOOL translate) { (void)name; return translate ? 0.75 : 0; }
NSArray *ShackAutoConfigKnownArgs(NSString *app) { return [app.lastPathComponent isEqual:@"DREDGE.app"] ? @[@"-screen-fullscreen", @"1"] : nil; }

static void check(BOOL ok, NSString *what) {
    if (!ok) { fprintf(stderr, "FAIL: %s\n", what.UTF8String); exit(1); }
}

int main(void) {
    @autoreleasepool {
        NSString *app = @"/G/Home/Games/Heroic/DREDGE.app", *code = @"/G/Guests/Play.DREDGE/1", *group = @"/G";
        [NSUserDefaults.standardUserDefaults removeObjectForKey:@"displaySize.DREDGE"];

        NSDictionary<NSString *, NSString *> *vars;
        NSArray *args = ShackMacGameArguments(@[@"-x", @"SHACK_FPS=40", @"MTL_HUD_ENABLED=1", @"SHACK_RES=1280x720", @"KEEP=1"],
                                              @{@"SHACK_SCALE": @"1.5", @"SteamAppId": @"7"}, &vars);
        check([args isEqual:(@[@"-x", @"KEEP=1"])], @"MacShack's options leave the arguments");
        check([vars[@"SHACK_FPS"] isEqual:@"40"] && [vars[@"MTL_HUD_ENABLED"] isEqual:@"1"] && [vars[@"SHACK_SCALE"] isEqual:@"1.5"], @"and become variables");

        NSMutableDictionary *note = ShackMacLaunchNote(app, code, group, args, vars, NO, NO, nil);
        check([note[@"app"] isEqual:app] && [note[@"code"] isEqual:code] && [note[@"logs"] isEqual:@"/G/Logs"] && [note[@"args"] isEqual:args], @"app, code, logs, args");
        check([note[@"fpsCap"] isEqual:@40] && [note[@"renderScale"] isEqual:@1.5] && [note[@"displaySize"] isEqual:@"1280x720"], @"SHACK_FPS, SHACK_SCALE, SHACK_RES win");
        check([note[@"env"] isEqual:(@{@"SHACK_FPS": @"40", @"SHACK_RES": @"1280x720", @"SHACK_SCALE": @"1.5"})], @"env holds the SHACK_* variables only");
        check([note[@"fixArgs"] isEqual:(@[@"-screen-fullscreen", @"1"])], @"AutoConfig.known's fix");
        check(!note[@"steam"] && !note[@"steamPid"] && [note[@"swapMB"] isEqual:@0] && note[@"metalHUD"], @"no Steam key; swap off; metalHUD");
        check([note[@"translate"] isEqual:@NO] && [note[@"requiresJIT"] isEqual:@NO], @"an arm64 game needs no JIT");
        note = ShackMacLaunchNote(app, code, group, @[@"/old"], @{@"SHACK_X": @"/old/y"}, YES, NO, ^NSString *(NSString *v) { return [v stringByReplacingOccurrencesOfString:@"/old" withString:@"/new"]; });
        check([note[@"args"] isEqual:@[@"/new"]] && [note[@"env"][@"SHACK_X"] isEqual:@"/new/y"], @"map rewrites arguments and env");
        check([note[@"translate"] isEqual:@YES] && [note[@"requiresJIT"] isEqual:@YES] && [note[@"fpsCap"] isEqual:@30] && [note[@"renderScale"] isEqual:@0.75] &&
              [note[@"displaySize"] isEqual:@""], @"without overrides: the tile's cap and scale, an Intel game translated with JIT");
        [NSUserDefaults.standardUserDefaults setObject:@"1024x768" forKey:@"displaySize.DREDGE"];
        check([ShackMacLaunchNote(app, code, group, @[], @{}, NO, YES, nil)[@"displaySize"] isEqual:@"1024x768"], @"the tile's size");
        [NSUserDefaults.standardUserDefaults removeObjectForKey:@"displaySize.DREDGE"];

        // Heroic's note, from host_start_game's request: gogdl's arguments, Heroic's env (its Advanced tab's
        // variables and Show FPS); Steam-looking variables stay out.
        BOOL hud = NO;
        NSDictionary *request = @{@"kind": @"mac", @"exe": [app stringByAppendingString:@"/Contents/MacOS/DREDGE"], @"args": @[@"-y", @"SHACK_FPS=50"],
                                  @"env": @{@"SHACK_SCALE": @"2", @"MTL_HUD_ENABLED": @"1", @"SteamAppId": @"7", @"HOME": @"/h"}, @"cwd": app, @"prefix": NSNull.null};
        note = ShackHeroicMacLaunchNote(request, app, code, group, NO, YES, &hud);
        check([note[@"args"] isEqual:@[@"-y"]] && [note[@"fpsCap"] isEqual:@50] && [note[@"renderScale"] isEqual:@2], @"Heroic's note: SHACK_* from its arguments and env");
        check([note[@"fixArgs"] isEqual:(@[@"-screen-fullscreen", @"1"])], @"Heroic's note: the known fix");
        check([note[@"env"] isEqual:(@{@"SHACK_FPS": @"50", @"SHACK_SCALE": @"2"})] && !note[@"steam"] && !note[@"steamPid"], @"Heroic's note: no Steam key or variable");
        check(hud && [note[@"requiresJIT"] isEqual:@YES], @"Heroic's Show FPS asks for the HUD");
        hud = YES;
        ShackHeroicMacLaunchNote(@{@"exe": @"/a"}, app, code, group, NO, NO, &hud);
        check(!hud, @"no HUD unless asked");
        printf("mac launch note ok\n");
    }
    return 0;
}
