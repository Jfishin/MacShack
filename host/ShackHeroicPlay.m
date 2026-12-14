#import "ShackHeroic.h"
#import "ShackHome.h"
#import "ShackInstaller.h"
#import "ShackLoader.h"
#import "ShackMacLaunchNote.h"
#import "ShackPlay.h"

// Games Heroic installed run in MacShack Play as Steam's do: a Windows game through Play's `run`, in its own Heroic
// prefix with its folder linked in; a Mac game prepared in place and handed over with Play's launch note. Heroic's games
// live in the shared home (<App Group>/Home/Games/Heroic), where Play reads them as they are.

// The .app around a Mac game's executable (gogdl hands over <app>/Contents/MacOS/<name>): DREDGE's install folder is
// DREDGE.app itself.
static NSString *AppAround(NSString *exe) {
    for (NSString *path = exe.stringByStandardizingPath; path.length > 1; path = path.stringByDeletingLastPathComponent)
        if ([path.pathExtension.lowercaseString isEqualToString:@"app"]) return path;
    return nil;
}

// What startSteamGame (ShackSteamClient.m) does for a Mac game Steam starts, without Steam's parts: prepared for Play
// in place (an Intel game translated, nothing prepared), and the same launch note (ShackMacLaunchNote.h: SHACK_* from
// Heroic's launcher arguments and environment over the tile's settings, and AutoConfig.known's fix for the game).
static int StartMacGame(NSDictionary *request, void (^ended)(int status)) {
    NSString *exe = [request[@"exe"] isKindOfClass:NSString.class] ? request[@"exe"] : nil;
    NSString *app = AppAround(exe).stringByResolvingSymlinksInPath, *group = ShackHomeGroup();
    if (!app) { ShackGameNotStarted([NSString stringWithFormat:@"Heroic's Mac game %@ is not inside an app.", exe.lastPathComponent]); return ENOENT; }
    NSString *name = app.lastPathComponent.stringByDeletingPathExtension;
    if (!group) { ShackGameNotStarted(@"MacShack has no App Group container: reinstall MacShack and MacShack Play."); return ENOENT; }
    NSString *arch = [ShackInstaller translationForAppPath:app];   // an Intel game: AArchX in Play
    NSError *failure = nil;
    NSString *code = [ShackInstaller playCodeRootForAppPath:app guests:[group stringByAppendingPathComponent:@"Guests"]
                                                 identifier:[ShackPlayHostBundleID() stringByAppendingString:@".play"] steam:NO
                                                 translated:arch != nil error:&failure];
    if (!code) {
        ShackGameNotStarted([NSString stringWithFormat:@"%@ could not be prepared for MacShack Play: %@", name, failure.localizedDescription]);
        return ENOEXEC;
    }
    NSDictionary *manifest = [NSDictionary dictionaryWithContentsOfFile:[group stringByAppendingFormat:@"/Guests/Play.%@/current.plist", name]];
    BOOL hud = NO;
    NSMutableDictionary *launch = ShackHeroicMacLaunchNote(request, app, code, group, arch != nil, [manifest[@"requiresJIT"] boolValue], &hud);
    NSString *notes = [group stringByAppendingPathComponent:@"Launch"];
    [NSFileManager.defaultManager createDirectoryAtPath:notes withIntermediateDirectories:YES attributes:nil error:NULL];
    if (![launch writeToFile:[notes stringByAppendingPathComponent:@"current.plist"] atomically:YES]) {
        ShackGameNotStarted([name stringByAppendingString:@" could not be handed to MacShack Play (its launch note was not written)."]);
        return EIO;
    }
    ShackHomePrefsSync();   // the game's settings for Play
    NSLog(@"[MacShack] Heroic's %@ runs in MacShack Play (code %@%@%@)", name, code, arch ? @", Intel" : @"",
          [launch[@"fixArgs"] count] ? [@", known fix " stringByAppendingString:[launch[@"fixArgs"] componentsJoinedByString:@" "]] : @"");
    // Heroic's Show FPS (MTL_HUD_ENABLED=1): Play's Metal HUD, as for a Steam game's launch options.
    NSString *exeName = [NSDictionary dictionaryWithContentsOfFile:[app stringByAppendingPathComponent:@"Contents/Info.plist"]][@"CFBundleExecutable"];
    ShackPlayStart(@"mac", hud ? @{@"name": name, @"hud": @"1"} : @{@"name": name}, ^(int status) {
        // The game's settings back, and its log and Unity's Player.log where they can be read, as for Steam's games.
        ShackHomePrefsSync();
        ShackHomeKeepGameLog(exeName);
        ended(status);
    });
    return 0;
}

int ShackHeroicPlayGame(NSDictionary *request, void (^ended)(int status)) {
    if ([request[@"kind"] isEqual:@"mac"]) return StartMacGame(request, ended);
    if (!ShackWindowsGamesSetUp()) {
        ShackGameNotStarted(@"Windows games are not set up yet: MacShack > Settings > Windows games.");
        return ENOENT;
    }
    NSDictionary *query = [ShackHeroic playQueryForRequest:request];
    if (!query) {
        ShackGameNotStarted([NSString stringWithFormat:@"Heroic's game %@ has no Wine prefix or no full path.", request[@"exe"]]);
        return EINVAL;
    }
    NSString *amazonFile = query[@"amazon"];   // Play removes it; this covers a start that never got that far
    ShackPlayStart(@"run", query, ^(int status) {
        if (amazonFile.length) [NSFileManager.defaultManager removeItemAtPath:amazonFile error:nil];
        ended(status);
    });
    return 0;
}
