#import "ShackLoader.h"
#import "ShackInstaller.h"
#import "ShackMirror.h"
#import "ShackPlay.h"
#import "ShackHome.h"

// Local Games' games run in MacShack Play, a fresh Play process each time, so games can follow one another without
// restarting MacShack. ponytail: the data is copied into the App Group
// per game; the one-time move to a shared home replaces the copy.

static void say(NSString *line) {   // Documents/Logs/play-mac-runs.txt, appended, one line per event
    NSLog(@"[MacShack] play-mac: %@", line);
    NSString *path = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES)[0] stringByAppendingPathComponent:@"Logs/play-mac-runs.txt"];
    NSString *text = [NSString stringWithFormat:@"%@  %@\n", [NSISO8601DateFormatter stringFromDate:NSDate.date timeZone:NSTimeZone.localTimeZone
                                                                                        formatOptions:NSISO8601DateFormatWithInternetDateTime], line];
    NSFileHandle *file = [NSFileHandle fileHandleForWritingAtPath:path];
    if (!file) { [text writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:NULL]; return; }
    [file seekToEndOfFile];
    [file writeData:[text dataUsingEncoding:NSUTF8StringEncoding]];
    [file closeFile];
}

static void refuse(NSString *why, NSString *line) { say(line); ShackGameNotStarted(why); }

void ShackPlayMacRun(NSString *name, NSString *driveApp, NSString *place, void (^ended)(int status)) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES)[0];
    NSString *group = [fm containerURLForSecurityApplicationGroupIdentifier:ShackPlayGroup(ShackPlayHostBundleID())].path;
    NSString *app = driveApp ?: [docs stringByAppendingFormat:@"/Games/%@.app", name];
    if (!group) { refuse(@"MacShack has no App Group container: reinstall MacShack and MacShack Play.", @"no App Group container"); return; }
    if (![fm fileExistsAtPath:app]) { refuse([name stringByAppendingString:@" is not in Local Games."], [@"no installed game at " stringByAppendingString:app]); return; }
    // The last run's report (MacShack's lines, then Play's) stays as play-mac-prev.txt.
    NSString *report = [docs stringByAppendingPathComponent:@"Logs/play-mac.txt"], *previous = [docs stringByAppendingPathComponent:@"Logs/play-mac-prev.txt"];
    [fm removeItemAtPath:previous error:NULL];
    [fm moveItemAtPath:report toPath:previous error:NULL];
    NSString *games = [group stringByAppendingPathComponent:@"Games"], *shared = [games stringByAppendingFormat:@"/%@.app", name];
    NSString *args = [app.stringByDeletingPathExtension stringByAppendingPathExtension:@"args"];
    NSString *sharedArgs = [shared.stringByDeletingPathExtension stringByAppendingPathExtension:@"args"];
    NSError *error = nil;
    if (driveApp) {   // it runs from the drive: nothing is copied
        shared = driveApp;
        sharedArgs = [group stringByAppendingFormat:@"/LocalGames/%@.args", name];
    } else {
        [fm createDirectoryAtPath:games withIntermediateDirectories:YES attributes:nil error:NULL];
        NSString *dataReport = ShackShareGameData([docs stringByAppendingPathComponent:@"Games"], games);   // BMAAData beside Batman
        if (dataReport.length) say(dataReport);
        if (![fm fileExistsAtPath:shared] && ![fm copyItemAtPath:app toPath:shared error:&error]) {
            refuse([NSString stringWithFormat:@"%@ could not be copied for MacShack Play: %@", name, error.localizedDescription],
                   [@"copy into the App Group failed: " stringByAppendingString:error.localizedDescription]);
            return;
        }
        if ([fm fileExistsAtPath:args]) { [fm removeItemAtPath:sharedArgs error:NULL]; [fm copyItemAtPath:args toPath:sharedArgs error:NULL]; }
    }
    NSString *arch = [ShackInstaller translationForAppPath:shared];   // x86_64 or i386: AArchX in Play, nothing prepared
    NSString *guests = [group stringByAppendingPathComponent:@"Guests"], *play = ShackPlayBundleID(ShackPlayHostBundleID());
    NSString *runs = shared;
    NSString *code = driveApp ? [ShackInstaller playCodeRootForDriveAppPath:shared place:place ?: driveApp guests:guests identifier:play steam:NO runs:&runs error:&error]
                              : [ShackInstaller playCodeRootForAppPath:shared guests:guests identifier:play steam:NO error:&error];
    NSString *unpacked = ShackMirrorReport();
    if (unpacked) say([name stringByAppendingFormat:@": %@", unpacked]);
    if (!code) {
        refuse([NSString stringWithFormat:@"%@ could not be prepared for MacShack Play: %@", name, error.localizedDescription],
               [@"not prepared for Play: " stringByAppendingString:error.localizedDescription]);
        return;
    }
    NSDictionary *manifest = [NSDictionary dictionaryWithContentsOfFile:[group stringByAppendingFormat:@"/Guests/Play.%@/current.plist", shared.lastPathComponent.stringByDeletingPathExtension]];
    // Memory tier: `swapMB.<Name>` (the tile's Memory swap), else `swapMB`, else off (launch arguments arrive as strings).
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    id swap = [defaults objectForKey:[@"swapMB." stringByAppendingString:name]] ?: [defaults objectForKey:@"swapMB"];
    NSMutableDictionary *launch = [@{@"app": runs, @"code": code, @"logs": [group stringByAppendingPathComponent:@"Logs"], @"argsFile": sharedArgs,
        @"translate": @(arch != nil), @"requiresJIT": @([manifest[@"requiresJIT"] boolValue] || arch),
        @"fpsCap": @(ShackGameFrameCap(name, arch != nil)), @"renderScale": @(ShackGameRenderScale(name)),
        @"swapMB": @([swap integerValue])} mutableCopy];
    NSString *displaySize = [defaults stringForKey:[@"displaySize." stringByAppendingString:name]];
    if (displaySize.length) launch[@"displaySize"] = displaySize;
    if (driveApp) launch[@"asIs"] = @YES;   // ShackGamePrepareProcess writes nothing into it
    NSString *notes = [group stringByAppendingPathComponent:@"Launch"];
    [fm createDirectoryAtPath:notes withIntermediateDirectories:YES attributes:nil error:NULL];
    if (![launch writeToFile:[notes stringByAppendingPathComponent:@"current.plist"] atomically:YES]) {
        refuse([name stringByAppendingString:@" could not be handed to MacShack Play (its launch note was not written)."], @"launch note not written");
        return;
    }
    NSString *exe = [NSDictionary dictionaryWithContentsOfFile:[shared stringByAppendingPathComponent:@"Contents/Info.plist"]][@"CFBundleExecutable"];
    unsigned long long size = 0;   // what a game on the drive takes on the device
    if (driveApp && !arch) for (NSString *file in [fm enumeratorAtPath:code]) size += [fm attributesOfItemAtPath:[code stringByAppendingPathComponent:file] error:NULL].fileSize;
    say([NSString stringWithFormat:@"%@: code %@%@, starting MacShack Play", name, code, !driveApp ? @"" : arch ? @" (on the drive, nothing prepared)"
        : [NSString stringWithFormat:@" (%.1f MB here, the game on the drive)", size / 1e6]]);
    NSMutableDictionary<NSString *, NSString *> *query = [@{@"name": name} mutableCopy];
    if (driveApp) query[@"drive"] = [place componentsSeparatedByString:@"/"].firstObject ?: @"";
    if ([defaults boolForKey:[@"hud." stringByAppendingString:name]]) query[@"hud"] = @"1";   // the tile's Metal HUD
    ShackPlayStart(@"mac", query, ^(int status) {
        ShackHomeKeepGameLog(exe);   // the game's log into MacShack's Documents/Logs, where AutoConfig and devicectl read it
        say([NSString stringWithFormat:@"%@ ended (%d)", name, status]);
        if (ended) ended(status);
    });
}
