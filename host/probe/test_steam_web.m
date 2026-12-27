// Mac check: Steam's Compatibility page is shown and gets MacShack Play's panel, and Resume in Steam's menu for a running
// game always brings the game to the front (host/ShackSteamWeb.m), on the script
// of the Steam client MacShack pins: steamui/chunk~2dcc5aaf7.js from the package steamui_websrc_all in
// host/steam_client_osx.manifest (test_steam_setup.swift downloads and unpacks the client).
//   clang -fobjc-arc -Ihost host/ShackSteamWeb.m host/probe/test_steam_web.m -framework Foundation -framework CoreGraphics -o /tmp/t
//   /tmp/t <steamui/chunk~2dcc5aaf7.js> host/steam-compat-panel.js && node /tmp/steam-web-patched.js
// Expect `steam web ok`, and node to say nothing (the patched script still parses).
#import "ShackSteamWeb.h"

static int gFailed;
#define CHECK(c) do { if (!(c)) { printf("FAILED line %d: %s\n", __LINE__, #c); gFailed = 1; } } while (0)
static NSUInteger count(NSData *in, NSString *text) {
    NSUInteger n = 0;
    NSData *t = [text dataUsingEncoding:NSUTF8StringEncoding];
    for (NSRange r = NSMakeRange(0, in.length); (r = [in rangeOfData:t options:0 range:r]).location != NSNotFound; n++)
        r = NSMakeRange(NSMaxRange(r), in.length - NSMaxRange(r));
    return n;
}

int main(int argc, char **argv) {
    if (argc < 3) { printf("usage: %s <chunk~2dcc5aaf7.js> <steam-compat-panel.js>\n", argv[0]); return 2; }
    NSData *script = [NSData dataWithContentsOfFile:@(argv[1])];
    NSString *panel = [NSString stringWithContentsOfFile:@(argv[2]) encoding:NSUTF8StringEncoding error:nil];
    CHECK(script && panel);

    NSString *facts = ShackSteamWebFacts(CGSizeMake(1032, 1376), 2, 120);   // a 13-inch iPad Pro, held upright
    CHECK([facts containsString:@"\"data\":\"904x680\""] && [facts containsString:@"\"data\":\"1664x1248\""] &&
          [facts containsString:@"\"data\":\"2752x2064\""] && [facts containsString:@"\"hz\":120"]);

    NSString *why = @"unset";
    NSData *patched = ShackSteamWebPatch(script, panel, facts, &why);
    CHECK(patched && !why);
    CHECK(count(patched, @"(0,f.CI)()&&o.push({title:(0,A.we)(\"#AppProperties_CompatibilityPage\")") == 0);
    CHECK(count(patched, @"true&&o.push({title:(0,A.we)(\"#AppProperties_CompatibilityPage\")") == 2);
    CHECK(count(patched, @"(0,i.jsx)(MacShackPlayOptions,{...e})") == 1 && count(patched, @"MacShackPlayOptions=(0,a.PA)(e=>(") == 1);
    CHECK(count(patched, @"MACSHACK_SCREEN") >= 1 && count(patched, facts) == 1);
    CHECK(count(patched, @"get is_invalid_os_type(){return false}") == 1 && count(patched, @"%PANEL%") == 0 && count(patched, @"%FACTS%") == 0);
    CHECK(patched.length > script.length);

    // The running game's page: Resume and its link, on top of the Compatibility page and without it (Steam Play not set up).
    NSString *guarded = @"0!=n.length&&(n.forEach(e=>e.NavigateToRunningApp()),SteamClient.Apps.RaiseWindowForGame(e.gameid))",
             *always = @"let n=j.oy.WindowStore.GetOverlayInstances(e.appid);(n.forEach(e=>e.NavigateToRunningApp()),SteamClient.Apps.RaiseWindowForGame(e.gameid))}";
    NSData *stock = ShackSteamWebPatchGameMenu(script, &why);
    CHECK(stock && !why && count(script, guarded) == 1 && count(stock, guarded) == 0 && count(stock, always) == 1);
    NSData *both = ShackSteamWebPatchGameMenu(patched, &why);
    CHECK(both && !why && count(both, always) == 1 && count(both, @"(0,i.jsx)(MacShackPlayOptions,{...e})") == 1);
    CHECK(count(script, @"e.AppOverlay.Root(i)") == 1 && count(both, @"e.AppOverlay.Root(i)") == 0);
    CHECK(count(script, @"NavigateToStandaloneAppRunningControls(e,t=!1){this.Navigate(d.BV.GamepadUI.AppOverlay.Root(e),t,!0)}") == 1);   // !0: not when it is there already
    CHECK(!ShackSteamWebPatchGameMenu(both, &why) && why);   // not there (any more): said
    CHECK(!ShackSteamWebPatchGameMenu([@"console.log(1)" dataUsingEncoding:NSUTF8StringEncoding], &why) && !why);
    // The page the menu is (ShackSteamMenu.m's link) and its two buttons are still in Steam's script.
    CHECK(count(script, @"[\"open/apprunningcontrols\",") == 1);
    CHECK(count(script, @"{strKey:\"resume\",strLabel:") == 1 && count(script, @"{strKey:\"exit\",strLabel:") == 1);
    [both writeToFile:@"/tmp/steam-web-patched.js" atomically:YES];

    // A script Valve changed: one search string gone, the whole script is left alone, and the reason names it.
    NSMutableData *changed = [script mutableCopy];
    NSRange tab = [changed rangeOfData:[@"Compatibility:{visible:t&&(0,f.CI)()" dataUsingEncoding:NSUTF8StringEncoding] options:0 range:NSMakeRange(0, changed.length)];
    CHECK(tab.location != NSNotFound);
    if (tab.location != NSNotFound) ((char *)changed.mutableBytes)[tab.location] = 'c';
    CHECK(!ShackSteamWebPatch(changed, panel, facts, &why) && [why containsString:@"Settings entry: expected 1, found 0"]);

    // Any other script: not ours, no reason. Valve's newer page: not patched, and said so.
    CHECK(!ShackSteamWebPatch([@"console.log(1)" dataUsingEncoding:NSUTF8StringEncoding], panel, facts, &why) && !why);
    CHECK(!ShackSteamWebPatch([@"x(\"#AppProperties_Compat_SelectTool\")" dataUsingEncoding:NSUTF8StringEncoding], panel, facts, &why) && why);

    // The hooks' answer is off until MacShack turns it on (ShackSteamWebInstall, iOS).
    CHECK(ShackSteamWebOpen(argv[1]) == -1);

    if (!gFailed) printf("steam web ok\n");
    return gFailed;
}
