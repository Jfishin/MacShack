// Mac check: what Steam says of an achievement reaches Documents/Logs/achievements.log (host/ShackSteamWeb.m). The pinned
// client's script is patched, the lines put into it run in Node with a stand-in SteamClient, and what they write to the
// console is followed as Steam's logs/webhelper_js.txt; Steam's toasts become files for MacShack Play's card
// (test_achievement_cards.swift goes on from there). Nothing of the Mac's Steam is used.
//   clang -fobjc-arc -Ihost host/ShackSteamWeb.m host/probe/test_steam_achievements.m -framework Foundation -framework CoreGraphics -o /tmp/t
//   /tmp/t <steamui/chunk~2dcc5aaf7.js> && node --check /tmp/steam-achievements-patched.js   (the script: see test_steam_web.m)
// Expect `steam achievements ok`, and node to say nothing.
#import "ShackSteamWeb.h"

static int gFailed;
#define CHECK(c) do { if (!(c)) { printf("FAILED line %d: %s\n", __LINE__, #c); gFailed = 1; } } while (0)
static NSString *const kNode =
    @"const fs=require('fs'),[,out,code]=process.argv;let seen=[];"
    "console.log=t=>fs.appendFileSync(out,'[2026-12-29 18:54:30] SteamUI: INFO: '+t+'\\n');"
    "const on=n=>f=>{seen[n]=f};"
    "const u={uM:{ok:5},R8:{deserializeBinary:d=>({toObject:()=>d})}},v={oy:{MainInstanceUIMode:4}},set={achievement_notification_toast:true},w={rV:{clientSettings:set}};"
    "const run=SteamClient=>eval(code.replace(/,$/,''));"
    "run({GameSessions:{RegisterForAchievementNotification:on(0)},Notifications:{RegisterForNotifications:on(1)}});"
    "console.log('Login: OnLoginUsersChanged somebody');"
    "seen[0]({unAppID:480,nMaxProgress:1,nCurrentProgress:1,achievement:{strID:'WIN',strName:'\\u00dcber \"it\"\\nnow',strDescription:'x'.repeat(700),"
    "strImage:'/userdata/12345/76561197960287930.jpg',bAchieved:true}});"
    "seen[1](1,20,{secret:1});seen[1](2,5,{achievement_id:'WIN',current_progress:3,max_progress:10});"
    "for(const off of [{achievement_notification_toast:false},{disable_all_toasts:true},{disable_toasts_in_game:true}]){"
    "w.rV.clientSettings={...set,...off};seen[1](3,5,{achievement_id:'OFF'})}w.rV.clientSettings=set;"
    "const loop={};loop.me=loop;seen[0](loop);"        // JSON refuses it: said, not thrown into Steam's page
    "run({Notifications:{RegisterForNotifications:on(1)}});";   // a Steam without one of the two

int main(int argc, char **argv) {
    if (argc < 2) { printf("usage: %s <chunk~2dcc5aaf7.js>\n", argv[0]); return 2; }
    NSData *script = [NSData dataWithContentsOfFile:@(argv[1])];
    NSString *why = @"unset";
    NSData *patched = ShackSteamWebPatchAchievements(script, &why);
    CHECK(patched && !why);
    if (!patched) { printf("%s\n", why.UTF8String); return 1; }
    [patched writeToFile:@"/tmp/steam-achievements-patched.js" atomically:YES];
    NSArray *parts = [[[NSString alloc] initWithData:patched encoding:NSUTF8StringEncoding] componentsSeparatedByString:@"/*MacShack*/"];
    CHECK(parts.count == 3);
    CHECK([[parts[0] stringByAppendingString:[parts[2] substringFromIndex:1]] isEqualToString:[[NSString alloc] initWithData:script encoding:NSUTF8StringEncoding]]);
    CHECK(ShackSteamWebPatchAchievements(ShackSteamWebPatchGameMenu(script, NULL), &why) && !why);   // on top of the other one

    // A script Valve changed is left whole, with the reason; another script is not ours.
    for (NSString *text in @[@"[u.uM.ok]:{proto:u.R8", @"Init(){SteamClient.Notifications.Reg", @"function Ce(e){return()=>w.rV"]) {
        NSMutableData *changed = [script mutableCopy];
        NSRange at = [changed rangeOfData:[text dataUsingEncoding:NSUTF8StringEncoding] options:0 range:NSMakeRange(0, changed.length)];
        CHECK(at.location != NSNotFound);
        if (at.location != NSNotFound) ((char *)changed.mutableBytes)[at.location + 1] = '_';
        CHECK(!ShackSteamWebPatchAchievements(changed, &why) && [why containsString:@"not there exactly once"]);
    }
    CHECK(!ShackSteamWebPatchAchievements([@"console.log(1)" dataUsingEncoding:NSUTF8StringEncoding], &why) && !why);

    NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *steam = [dir stringByAppendingPathComponent:@"webhelper_js.txt"], *ours = [dir stringByAppendingPathComponent:@"achievements.log"];
    [@"[2026-12-28 10:00:00] SteamUI: INFO: [MacShack achievement]an earlier run's\n" writeToFile:steam atomically:YES encoding:NSUTF8StringEncoding error:nil];
    NSURL *cards = [NSURL fileURLWithPath:[dir stringByAppendingPathComponent:@"cards"]];
    __block int left = 0;
    CFAbsoluteTime began = CFAbsoluteTimeGetCurrent();
    __block CFAbsoluteTime came = 0;
    ShackSteamWebFollowAchievements(steam, ours, ^(NSString *line) { came = CFAbsoluteTimeGetCurrent(); left += ShackSteamWebLeaveCard(line, cards, @"com.example.macshack.achievement"); });
    sleep(2);   // it watches the file by now
    NSTask *node = [NSTask new];
    node.executableURL = [NSURL fileURLWithPath:@"/usr/bin/env"];
    node.arguments = @[@"node", @"-e", kNode, steam, parts[1]];
    CHECK([node launchAndReturnError:nil]);
    [node waitUntilExit];
    CHECK(node.terminationStatus == 0);
    CFAbsoluteTime wrote = CFAbsoluteTimeGetCurrent();
    sleep(3);
    CHECK(came > began && came - wrote < 0.2);   // when Steam writes, not at the next look a second later
    NSArray<NSString *> *files = [NSFileManager.defaultManager contentsOfDirectoryAtPath:cards.path error:nil];
    CHECK(left == 1 && files.count == 1 && [files[0] hasSuffix:@".json"]);   // the toast: not `event`, not the ones switched off
    // A log that Steam starts again (another file, shorter) is followed on.
    [@"[2026-12-29 18:55:00] SteamUI: INFO: [MacShack achievement]again\n" writeToFile:steam atomically:YES encoding:NSUTF8StringEncoding error:nil];
    sleep(3);
    NSString *log = [NSString stringWithContentsOfFile:ours encoding:NSUTF8StringEncoding error:nil];
    printf("%s", log.UTF8String ?: "no log\n");
    NSArray<NSString *> *lines = [log componentsSeparatedByString:@"\n"];
    CHECK(lines.count == 12);   // eleven, and what follows the last newline
    if (lines.count == 12) {
        CHECK([lines[0] hasSuffix:@" subscribed to events"] && [lines[1] hasSuffix:@" subscribed to notifications"]);
        NSRange json = [lines[2] rangeOfString:@" event {"];
        NSDictionary *event = json.location == NSNotFound ? nil : [NSJSONSerialization JSONObjectWithData:
            [[lines[2] substringFromIndex:json.location + 7] dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
        CHECK([event[@"unAppID"] isEqual:@480] && [event[@"ui"] isEqual:@4] && [event[@"achievement"][@"strName"] isEqual:@"Über \"it\"\nnow"]);
        CHECK([event[@"achievement"][@"strDescription"] length] == 700 && [event[@"achievement"][@"strImage"] isEqual:@"/userdata/<id>/<id>.jpg"]);
        CHECK([lines[3] hasSuffix:@" notification {\"ui\":4,\"show\":true,\"achievement_id\":\"WIN\",\"current_progress\":3,\"max_progress\":10}"]);
        for (int i = 4; i < 7; i++) CHECK([lines[i] containsString:@"\"show\":false"]);
        CHECK([lines[7] containsString:@" event not read: TypeError"]);
        CHECK([lines[8] containsString:@" NOT subscribed to events: TypeError"] && [lines[9] hasSuffix:@" subscribed to notifications"]);
        CHECK([lines[10] hasSuffix:@" again"]);
    }
    CHECK(log && ![log containsString:@"somebody"] && ![log containsString:@"secret"] && ![log containsString:@"earlier"]);
    [NSFileManager.defaultManager removeItemAtPath:dir error:nil];
    if (!gFailed) printf("steam achievements ok\n");
    return gFailed;
}
