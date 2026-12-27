#import "ShackSteamDrive.h"
#import "ShackDrive.h"
#import "ShackSteamPlay.h"
#import "vendor/fishhook.h"
#import <copyfile.h>
#import <dlfcn.h>
#import <fcntl.h>
#import <stdatomic.h>
#import <sys/stat.h>
#import <sys/time.h>
#import <sys/xattr.h>
#import <utime.h>

static NSFileManager *files(void) { return NSFileManager.defaultManager; }
static NSURL *gLog;
static void say(NSString *line) {
    NSLog(@"[MacShack] Steam on the drive: %@", line);
    NSURL *log = gLog;
    if (!log) return;
    static NSObject *lock;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ lock = [NSObject new]; });
    @synchronized (lock) {
        NSData *data = [[NSString stringWithFormat:@"%@  %@\n", [NSISO8601DateFormatter stringFromDate:NSDate.date timeZone:NSTimeZone.localTimeZone formatOptions:NSISO8601DateFormatWithInternetDateTime], line]
                        dataUsingEncoding:NSUTF8StringEncoding];
        NSFileHandle *file = [NSFileHandle fileHandleForWritingToURL:log error:NULL];
        if (!file) { [data writeToURL:log atomically:YES]; return; }
        [file seekToEndOfFile];
        [file writeData:data];
        [file closeFile];
    }
}

// MARK: a manifest's text

// A value at the manifest's top level (one tab in).
static NSString *value(NSString *text, NSString *key) {
    NSRegularExpression *line = [NSRegularExpression regularExpressionWithPattern:[NSString stringWithFormat:@"^\\t\"%@\"\\s+\"(.*)\"\\s*$", key] options:NSRegularExpressionAnchorsMatchLines error:NULL];
    NSTextCheckingResult *r = [line firstMatchInString:text options:0 range:NSMakeRange(0, text.length)];
    return r ? [text substringWithRange:[r rangeAtIndex:1]] : nil;
}
static NSString *setting(NSString *text, NSString *key, NSString *to) {
    NSString *line = [NSString stringWithFormat:@"\t\"%@\"\t\t\"%@\"", key, to];
    NSRegularExpression *old = [NSRegularExpression regularExpressionWithPattern:[NSString stringWithFormat:@"^\\t\"%@\"[^\\n]*$", key] options:NSRegularExpressionAnchorsMatchLines error:NULL];
    NSTextCheckingResult *r = [old firstMatchInString:text options:0 range:NSMakeRange(0, text.length)];
    if (r) return [text stringByReplacingCharactersInRange:r.range withString:line];
    NSRange open = [text rangeOfString:@"{\n"];
    return open.length ? [text stringByReplacingCharactersInRange:open withString:[NSString stringWithFormat:@"{\n%@\n", line]] : text;
}
static NSString *depots(NSString *text) {     // "367522:6809616861563627670", for the log
    NSRange block = [text rangeOfString:@"\"InstalledDepots\""];
    if (!block.length) return @"none";
    NSRange end = [text rangeOfString:@"\n\t}" options:0 range:NSMakeRange(NSMaxRange(block), text.length - NSMaxRange(block))];
    NSString *its = [text substringWithRange:NSMakeRange(block.location, (end.length ? end.location : text.length) - block.location)];
    NSMutableArray *all = [NSMutableArray array];
    NSRegularExpression *one = [NSRegularExpression regularExpressionWithPattern:@"\"(\\d+)\"\\s*\\{\\s*\"manifest\"\\s+\"(\\d+)\"" options:0 error:NULL];
    for (NSTextCheckingResult *r in [one matchesInString:its options:0 range:NSMakeRange(0, its.length)])
        [all addObject:[NSString stringWithFormat:@"%@:%@", [its substringWithRange:[r rangeAtIndex:1]], [its substringWithRange:[r rangeAtIndex:2]]]];
    return all.count ? [all componentsJoinedByString:@" "] : @"none";
}
static NSString *stateLine(NSString *text) {
    return [NSString stringWithFormat:@"state %@, build %@ of %@, to download %@, depots %@", value(text, @"StateFlags"), value(text, @"buildid"),
            value(text, @"TargetBuildID") ?: value(text, @"buildid"), value(text, @"BytesToDownload") ?: @"0", depots(text)];
}
static NSArray<NSString *> *manifests(NSString *steamapps) {
    return [[[files() contentsOfDirectoryAtPath:steamapps error:NULL] filteredArrayUsingPredicate:
             [NSPredicate predicateWithFormat:@"SELF BEGINSWITH 'appmanifest_' AND SELF ENDSWITH '.acf'"]] sortedArrayUsingSelector:@selector(compare:)];
}
static NSString *manifestText(NSString *folder, NSString *name) {
    return [NSString stringWithContentsOfFile:[folder stringByAppendingPathComponent:name] encoding:NSUTF8StringEncoding error:NULL];
}

// MARK: what is there

NSArray<NSString *> *ShackSteamDriveFind(NSURL *folder) {
    BOOL (^is)(NSString *) = ^BOOL(NSString *at) {
        BOOL dir = NO;
        return [files() fileExistsAtPath:[at stringByAppendingPathComponent:@"steamapps/common"] isDirectory:&dir] && dir && manifests([at stringByAppendingPathComponent:@"steamapps"]).count;
    };
    if (is(folder.path)) return @[@""];
    NSMutableArray *all = [NSMutableArray array];
    for (NSString *name in [[files() contentsOfDirectoryAtPath:folder.path error:NULL] sortedArrayUsingSelector:@selector(localizedStandardCompare:)])
        if (![name hasPrefix:@"."] && is([folder.path stringByAppendingPathComponent:name])) [all addObject:name];
    return all;
}

@interface ShackSteamDriveGame ()
@property (nonatomic) NSString *app, *name, *folder, *left, *text;     // text: Steam's manifest for it
@property (nonatomic) BOOL windows;
@end
@implementation ShackSteamDriveGame
@end

NSSet<NSString *> *ShackSteamDriveInstalled(NSString *steamRoot, NSURL *group) {
    NSMutableSet *all = [NSMutableSet set];
    for (NSString *at in @[steamRoot, [group.path stringByAppendingPathComponent:@"SteamLibrary"]])
        for (NSString *name in manifests([at stringByAppendingPathComponent:@"steamapps"])) [all addObject:[[name substringFromIndex:12] stringByDeletingPathExtension]];
    return all;
}

static NSString *gigabytes(long long bytes) { return [NSString stringWithFormat:@"%.1f GB", bytes / 1e9]; }
static NSString *const kSharedApp = @"228980", *const kSharedFolder = @"Steamworks Shared";    // Steam's own redistributables

// Whether the game's files are all there, and for which system.
static void inspect(ShackSteamDriveGame *game, NSString *folder, long long wanted, NSString *noWindows) {
    long long there = 0;
    BOOL mac = [files() fileExistsAtPath:[folder stringByAppendingPathComponent:@"Contents/MacOS"]], windows = NO;    // some are the bundle itself
    NSDirectoryEnumerator<NSURL *> *all = [files() enumeratorAtURL:[NSURL fileURLWithPath:folder isDirectory:YES] includingPropertiesForKeys:@[NSURLFileSizeKey, NSURLIsDirectoryKey]
                                                          options:0 errorHandler:^BOOL(NSURL *url, NSError *error) { return YES; }];
    NSString *inApp = nil;
    for (NSURL *one in all) {
        NSDictionary *its = [one resourceValuesForKeys:@[NSURLFileSizeKey, NSURLIsDirectoryKey] error:NULL];
        NSString *kind = one.pathExtension.lowercaseString;
        if ([its[NSURLIsDirectoryKey] boolValue]) {
            if ([kind isEqual:@"app"] && [files() fileExistsAtPath:[one.path stringByAppendingPathComponent:@"Contents/MacOS"]]) { mac = YES; if (!inApp || ![one.path hasPrefix:inApp]) inApp = [one.path stringByAppendingString:@"/"]; }
            continue;
        }
        there += [its[NSURLFileSizeKey] longLongValue];
        if ([kind isEqual:@"exe"] && !(inApp && [one.path hasPrefix:inApp])) windows = YES;
    }
    game.windows = windows;
    if (there < wanted / 100 * 98) game.left = [NSString stringWithFormat:@"only %@ of its %@ are on the drive", gigabytes(there), gigabytes(wanted)];
    else if (mac && windows) game.left = @"it has both Mac and Windows programs, so MacShack can't tell which version it is";
    else if (!mac && !windows) game.left = @"no program was found in its folder";
    else if (windows) game.left = noWindows;
}

NSArray<ShackSteamDriveGame *> *ShackSteamDriveLook(NSURL *library, NSSet<NSString *> *installed, NSString *noWindows) {
    NSString *steamapps = [library.path stringByAppendingPathComponent:@"steamapps"];
    NSMutableArray *all = [NSMutableArray array];
    for (NSString *name in manifests(steamapps)) {
        NSString *text = manifestText(steamapps, name), *app = value(text ?: @"", @"appid"), *folder = value(text ?: @"", @"installdir");
        if ([app isEqual:kSharedApp]) continue;
        ShackSteamDriveGame *game = [ShackSteamDriveGame new];
        game.app = app ?: [[name substringFromIndex:12] stringByDeletingPathExtension];
        game.name = value(text ?: @"", @"name") ?: folder ?: game.app;
        game.folder = folder ?: @"";
        game.text = text;
        [all addObject:game];
        if (!app.length || app.longLongValue <= 0 || ![name isEqual:[NSString stringWithFormat:@"appmanifest_%@.acf", app]] || !folder.length || [folder containsString:@"/"] || [folder hasPrefix:@"."]) {
            game.left = @"its Steam manifest can't be read";
            continue;
        }
        long long flags = value(text, @"StateFlags").longLongValue, download = value(text, @"BytesToDownload").longLongValue, size = value(text, @"SizeOnDisk").longLongValue;
        NSString *build = value(text, @"buildid"), *target = value(text, @"TargetBuildID");
        BOOL newer = target.longLongValue && ![target isEqual:build], dir = NO;
        NSString *at = [steamapps stringByAppendingFormat:@"/common/%@", folder];
        if (![files() fileExistsAtPath:at isDirectory:&dir] || !dir) game.left = [NSString stringWithFormat:@"its files aren't on the drive (%@)", gigabytes(size)];
        else if (flags != 4 && !(flags == 6 && !newer && !download)) {     // 4: installed; 2: an update is wanted, here with nothing to load
            game.left = flags == 6 && newer ? @"it needs an update: let Steam on your computer finish it" : @"its download isn't finished: let Steam on your computer finish it";
            if (newer || flags != 6) {      // the files may be missing on top of that
                NSString *left = game.left;
                game.left = nil;
                inspect(game, at, size, nil);
                if (![game.left hasPrefix:@"only"]) game.left = left;
            }
        } else if ([installed containsObject:app]) game.left = @"it is installed on this device already";
        else inspect(game, at, size, noWindows);
    }
    return all;
}

// MARK: Steam's library here

@interface ShackSteamDriveLibrary : NSObject {
@public
    NSString *place, *library, *folder;    // "<library>/<folder>"
    NSString *path, *contentID;            // ours
    NSString *root;                        // on the drive, now
    NSString *latest;                      // the drive's manifests as they were at the start
    NSArray<ShackSteamDriveGame *> *games; // Steam's
    NSMutableDictionary<NSString *, NSString *> *made;     // manifest → its text as Steam got it
}
@end
@implementation ShackSteamDriveLibrary
@end

static NSArray<ShackSteamDriveLibrary *> *gReady = nil;     // for the next Setup, and from then on Steam's
static _Thread_local BOOL gOurs;                            // MacShack's own work is not the guard's business

static NSString *home(NSURL *group) { return [group.path stringByAppendingPathComponent:@"SteamDrive"]; }

// The links again: the drive's path can change with every plugging in. Only links go, never what they lead to.
static void link_(ShackSteamDriveLibrary *one) {
    gOurs = YES;
    NSString *common = [one->path stringByAppendingPathComponent:@"steamapps/common"];
    for (NSString *name in [files() contentsOfDirectoryAtPath:common error:NULL]) {
        const char *at = [common stringByAppendingPathComponent:name].fileSystemRepresentation;
        struct stat info;
        if (lstat(at, &info)) continue;
        if (S_ISLNK(info.st_mode)) unlink(at);
        else if (S_ISDIR(info.st_mode) && ![name isEqual:kSharedFolder]) rmdir(at);     // an empty one that Steam made
    }
    for (ShackSteamDriveGame *game in one->games)
        symlink([one->root stringByAppendingFormat:@"/steamapps/common/%@", game.folder].fileSystemRepresentation, [common stringByAppendingPathComponent:game.folder].fileSystemRepresentation);
    gOurs = NO;
}

static void keepManifests(NSString *steamapps, NSString *to) {
    [files() createDirectoryAtPath:to withIntermediateDirectories:YES attributes:nil error:NULL];
    for (NSString *name in [manifests(steamapps) arrayByAddingObject:@"../libraryfolder.vdf"]) {
        NSData *data = [NSData dataWithContentsOfFile:[steamapps stringByAppendingPathComponent:name]];
        [data writeToFile:[to stringByAppendingPathComponent:name.lastPathComponent] atomically:YES];
    }
}

static ShackSteamDriveLibrary *layOut(NSString *place, NSURL *group, NSURL *backup, NSSet *installed, NSString *noWindows, NSString **why) {
    ShackSteamDriveLibrary *one = [ShackSteamDriveLibrary new];
    NSRange slash = [place rangeOfString:@"/"];
    one->place = place;
    one->library = slash.length ? [place substringToIndex:slash.location] : place;
    one->folder = slash.length ? [place substringFromIndex:NSMaxRange(slash)] : @"";
    NSError *error = nil;
    NSURL *open = [ShackDrive openLibrary:one->library inGroup:group play:NO error:&error];
    if (!open) { *why = @"its external drive isn't plugged in"; return nil; }
    one->root = one->folder.length ? [open.path stringByAppendingPathComponent:one->folder] : open.path;
    NSString *steamapps = [one->root stringByAppendingPathComponent:@"steamapps"];
    if (!manifests(steamapps).count) { *why = @"it isn't on the drive any more"; return nil; }
    NSString *key = [NSString stringWithFormat:@"%@-%@", one->library, one->folder.length ? one->folder : @"library"];

    // The drive's manifests, before Steam sees anything of it
    NSString *kept = [backup.path stringByAppendingPathComponent:key], *first = [kept stringByAppendingPathComponent:@"first"];
    if (![files() fileExistsAtPath:first]) {
        NSString *half = [kept stringByAppendingPathComponent:@".first"];
        [files() removeItemAtPath:half error:NULL];
        keepManifests(steamapps, half);
        if (manifests(half).count != manifests(steamapps).count || ![files() moveItemAtPath:half toPath:first error:NULL]) { *why = @"its manifests could not be copied to this device first"; return nil; }
    }
    one->latest = [kept stringByAppendingPathComponent:@"latest"];
    [files() removeItemAtPath:one->latest error:NULL];
    keepManifests(steamapps, one->latest);

    NSMutableArray *games = [NSMutableArray array];
    for (ShackSteamDriveGame *game in ShackSteamDriveLook([NSURL fileURLWithPath:one->root isDirectory:YES], installed, noWindows)) {
        say([NSString stringWithFormat:@"%@ %@: %@; %@", game.app, game.name, game.left ? [@"left out, " stringByAppendingString:game.left] : game.windows ? @"Windows" : @"Mac", stateLine(game.text ?: @"")]);
        if (!game.left) [games addObject:game];
    }
    one->games = games;

    one->path = [home(group) stringByAppendingPathComponent:key];
    NSString *mine = [one->path stringByAppendingPathComponent:@"steamapps"];
    for (NSString *folder in @[@"common", @"downloading", @"compatdata"])
        if (![files() createDirectoryAtPath:[mine stringByAppendingPathComponent:folder] withIntermediateDirectories:YES attributes:nil error:&error]) { *why = error.localizedDescription; return nil; }
    NSString *about = manifestText(one->path, @"libraryfolder.vdf");
    one->contentID = about ? value(about, @"contentid") : nil;
    if (!one->contentID.length) {
        one->contentID = [NSString stringWithFormat:@"%llu", ((unsigned long long)arc4random() << 31) ^ arc4random()];
        [[NSString stringWithFormat:@"\"libraryfolder\"\n{\n\t\"contentid\"\t\t\"%@\"\n\t\"label\"\t\t\"External drive\"\n}\n", one->contentID]
            writeToFile:[one->path stringByAppendingPathComponent:@"libraryfolder.vdf"] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    }
    // Made anew each time: what Steam wrote into them is about its wishes, and the files on the drive are as the drive's say.
    NSMutableDictionary *played = [NSMutableDictionary dictionary];
    for (NSString *name in manifests(mine)) {
        if ([name containsString:kSharedApp]) continue;
        played[name] = value(manifestText(mine, name) ?: @"", @"LastPlayed");
        [files() removeItemAtPath:[mine stringByAppendingPathComponent:name] error:NULL];
    }
    link_(one);
    one->made = [NSMutableDictionary dictionary];
    NSMutableArray *there = [NSMutableArray array];
    for (ShackSteamDriveGame *game in games) {
        NSString *name = [NSString stringWithFormat:@"appmanifest_%@.acf", game.app], *text = game.text;
        char to[PATH_MAX];
        ssize_t n = readlink([mine stringByAppendingFormat:@"/common/%@", game.folder].fileSystemRepresentation, to, sizeof to);
        if (n <= 0) { say([game.name stringByAppendingString:@": no link, left out"]); continue; }
        // Installed, and updated only when the player starts it (1), not by itself
        NSDictionary *as = @{@"StateFlags": @"4", @"AutoUpdateBehavior": @"1", @"ScheduledAutoUpdate": @"0", @"UpdateResult": @"0", @"BytesToDownload": @"0", @"BytesDownloaded": @"0",
                             @"BytesToStage": @"0", @"BytesStaged": @"0", @"TargetBuildID": value(text, @"buildid") ?: @"0",
                             @"LastPlayed": [NSString stringWithFormat:@"%lld", MAX([played[name] longLongValue], value(text, @"LastPlayed").longLongValue)]};
        for (NSString *k in as) text = setting(text, k, as[k]);
        if (![text writeToFile:[mine stringByAppendingPathComponent:name] atomically:YES encoding:NSUTF8StringEncoding error:NULL]) continue;
        one->made[name] = text;
        [there addObject:game];
    }
    one->games = there;
    if (!there.count) { *why = @"no game in it can be played from here yet"; return nil; }
    return one;
}

NSArray<NSString *> *ShackSteamDrivePrepare(NSArray<NSString *> *places, NSURL *group, NSString *steamRoot, NSURL *backup, NSURL *log, NSString *noWindows, double seconds) {
    gLog = log;
    NSMutableArray<NSString *> *left = [NSMutableArray array];
    NSMutableDictionary<NSString *, ShackSteamDriveLibrary *> *ready = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString *, NSString *> *whys = [NSMutableDictionary dictionary];
    dispatch_group_t all = dispatch_group_create();
    dispatch_queue_t queue = dispatch_queue_create("macshack.steam-drive", DISPATCH_QUEUE_CONCURRENT);
    NSSet *installed = ShackSteamDriveInstalled(steamRoot, group);
    for (NSString *place in places)
        dispatch_group_async(all, queue, ^{     // a drive that hangs takes only its own library
            NSString *why = nil;
            ShackSteamDriveLibrary *one = layOut(place, group, backup, installed, noWindows, &why);
            @synchronized (ready) { if (one) ready[place] = one; else whys[place] = why ?: @"?"; }
        });
    dispatch_group_wait(all, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC)));
    @synchronized (ready) {
        NSMutableArray *use = [NSMutableArray array];
        NSMutableSet *apps = [NSMutableSet set];
        for (NSString *place in places) {
            ShackSteamDriveLibrary *one = ready[place];
            if (one) {      // one game is in one library: the first that has it
                NSMutableArray *games = [NSMutableArray array];
                for (ShackSteamDriveGame *game in one->games) {
                    if (![apps containsObject:game.app]) { [apps addObject:game.app]; [games addObject:game]; continue; }
                    NSString *name = [NSString stringWithFormat:@"appmanifest_%@.acf", game.app];
                    [files() removeItemAtPath:[one->path stringByAppendingFormat:@"/steamapps/%@", name] error:NULL];
                    one->made[name] = nil;
                }
                one->games = games;
                [use addObject:one];
            } else {
                NSString *name = [place.lastPathComponent isEqual:[place componentsSeparatedByString:@"/"].firstObject] || [place hasSuffix:@"/"] ? @"Its Steam library" : place.lastPathComponent;
                [left addObject:[NSString stringWithFormat:@"%@: %@", name, whys[place] ?: @"the external drive doesn't answer"]];
                say([@"not connected: " stringByAppendingString:left.lastObject]);
            }
        }
        gReady = use;
    }
    return left;
}

void ShackSteamDriveSetup(NSString *steam, NSURL *group, BOOL windows) {
    if (!group) return;
    NSArray<ShackSteamDriveLibrary *> *ready = gReady ?: @[];
    if (!windows) for (ShackSteamDriveLibrary *one in ready) {
        for (ShackSteamDriveGame *game in one->games) {
            if (!game.windows) continue;
            NSString *name = [NSString stringWithFormat:@"appmanifest_%@.acf", game.app];
            [files() removeItemAtPath:[one->path stringByAppendingFormat:@"/steamapps/%@", name] error:NULL];
            one->made[name] = nil;
            say([game.name stringByAppendingString:@": left out, Steam Play isn't in place in this Steam"]);
        }
        one->games = [one->games filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"windows == NO"]];
        link_(one);
    }
    NSMutableSet *paths = [NSMutableSet set];
    for (ShackSteamDriveLibrary *one in ready) [paths addObject:one->path];
    NSRegularExpression *entry = [NSRegularExpression regularExpressionWithPattern:@"\"path\"\\t\\t\"([^\"]*/SteamDrive/[^\"]*)\"" options:0 error:NULL];
    for (NSString *file in @[@"steamapps/libraryfolders.vdf", @"config/libraryfolders.vdf"])
        ShackSteamPlayEdit([steam stringByAppendingPathComponent:file], nil, ^NSString *(NSString *text) {
            NSString *now = text;
            for (NSTextCheckingResult *r in [entry matchesInString:text options:0 range:NSMakeRange(0, text.length)]) {
                NSString *path = [text substringWithRange:[r rangeAtIndex:1]];
                if (![paths containsObject:path]) now = ShackVDFRemoveLibrary(now, path) ?: now;
            }
            for (ShackSteamDriveLibrary *one in ready) now = ShackVDFAddLibrary(now, one->path, @"External drive", one->contentID) ?: now;
            return [now isEqual:text] ? nil : now;
        });
    if (ready.count) ShackSteamPlayEdit([steam stringByAppendingPathComponent:@"config/config.vdf"], nil, ^NSString *(NSString *text) {
        NSString *now = text;
        for (ShackSteamDriveLibrary *one in ready)
            for (ShackSteamDriveGame *game in one->games) now = ShackVDFSetGameTool(now, game.app, game.windows ? ShackSteamPlayTool : nil) ?: now;
        return [now isEqual:text] ? nil : now;
    });
    for (ShackSteamDriveLibrary *one in ready) say([NSString stringWithFormat:@"Steam has %lu games of the drive's %@", (unsigned long)one->games.count, one->folder.length ? one->folder : @"library"]);
}

// MARK: starting one

static NSString *plain(NSString *path) { return [path hasPrefix:@"/private/"] ? [path substringFromIndex:8] : path; }
static NSString *below(NSString *path, NSString *folder) {     // what follows it, with its /; nil: elsewhere
    path = plain(path); folder = plain(folder);
    if (path.length < folder.length || [path compare:folder options:NSCaseInsensitiveSearch range:NSMakeRange(0, folder.length)] != NSOrderedSame) return nil;
    NSString *rest = [path substringFromIndex:folder.length];
    return !rest.length || [rest hasPrefix:@"/"] ? rest : nil;
}
static void guardRoots(void);

// The library's folder on the drive, opened again if it has to be, with the links as they must be now; nil: away. Blocks, 10 s at most.
static NSString *reopen(ShackSteamDriveLibrary *one) {
    NSURL *group = [NSURL fileURLWithPath:one->path.stringByDeletingLastPathComponent.stringByDeletingLastPathComponent isDirectory:YES];
    NSURL *open = [ShackDrive openLibrary:one->library inGroup:group play:NO error:NULL];
    if (!open) return nil;
    NSString *root = one->folder.length ? [open.path stringByAppendingPathComponent:one->folder] : open.path;
    @synchronized (one) {
        if (![root isEqual:one->root]) { one->root = root; link_(one); guardRoots(); }
    }
    return root;
}

NSString *ShackSteamDriveResolve(NSString *path, NSString **library, NSString **place, NSString **why) {
    *library = nil;
    for (ShackSteamDriveLibrary *one in gReady) {
        NSString *rest = below(path, one->path);
        if (![rest.lowercaseString hasPrefix:@"/steamapps/common/"] || [rest hasPrefix:[NSString stringWithFormat:@"/steamapps/common/%@/", kSharedFolder]]) continue;
        NSString *root = reopen(one);
        if (!root) { *why = @"The external drive isn't plugged in. Plug it back in, then start the game again."; return nil; }
        NSString *there = [root stringByAppendingString:rest];
        if (![files() fileExistsAtPath:there]) { *why = [NSString stringWithFormat:@"“%@” isn't on the external drive any more.", path.lastPathComponent]; return nil; }
        *library = one->library;
        if (place) *place = [NSString stringWithFormat:@"%@%@%@", one->library, one->folder.length ? [@"/" stringByAppendingString:one->folder] : @"", rest];
        return there;
    }
    return path;
}

NSString *ShackSteamDriveReport(void) {
    NSMutableArray *lines = [NSMutableArray array];
    for (ShackSteamDriveLibrary *one in gReady) {
        reopen(one);
        NSString *mine = [one->path stringByAppendingPathComponent:@"steamapps"], *theirs = [one->root stringByAppendingPathComponent:@"steamapps"];
        NSArray *now = manifests(mine);
        for (NSString *name in [one->made.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
            NSString *text = manifestText(mine, name), *was = stateLine(one->made[name]), *is = text ? stateLine(text) : @"GONE";
            [lines addObject:[NSString stringWithFormat:@"Steam's %@ %@: %@", value(one->made[name], @"appid"), value(one->made[name], @"name"),
                              [is isEqual:was] ? [@"as at the start, " stringByAppendingString:is] : [NSString stringWithFormat:@"WAS %@; IS %@", was, is]]];
        }
        for (NSString *name in now) if (!one->made[name]) [lines addObject:[NSString stringWithFormat:@"new in Steam's library: %@", name]];
        NSArray *before = manifests(one->latest), *there = manifests(theirs);
        NSMutableArray *changed = [NSMutableArray array];
        for (NSString *name in before)
            if (![[NSData dataWithContentsOfFile:[one->latest stringByAppendingPathComponent:name]] isEqual:[NSData dataWithContentsOfFile:[theirs stringByAppendingPathComponent:name]]]) [changed addObject:name];
        [lines addObject:!there.count ? @"the drive's own manifests: the drive isn't there" : changed.count || ![before isEqual:there]
            ? [NSString stringWithFormat:@"the drive's own manifests CHANGED: %@", [changed componentsJoinedByString:@" "]] : [NSString stringWithFormat:@"the drive's own %lu manifests: unchanged", (unsigned long)there.count]];
    }
    for (NSString *line in lines) say(line);
    return [lines componentsJoinedByString:@"\n"];
}

// MARK: the guard

// Steam's binaries (client 1788652215 and the Mac's current one) change files only with these, from the system library, and make no
// system call of their own (host/probe/test_steam_drive.m looks through the imports). Refused under the games' folders on the
// drive, spelled either way, and where Steam stages downloads and lays out new games in that library: "read-only file system".
// What only touches a file's looks (mode, dates, attributes) is skipped and said to be done, as Steam may do it before a start.
typedef struct { char mine[PATH_MAX], drive[PATH_MAX]; } Roots;
static Roots *_Atomic gRoots;
static _Atomic int gRootCount;

static void guardRoots(void) {
    NSArray<ShackSteamDriveLibrary *> *all = gReady;
    Roots *new = calloc(MAX(all.count, 1), sizeof *new);     // an old one stays: another thread may be reading it
    for (NSUInteger i = 0; i < all.count; i++) {
        strlcpy(new[i].mine, plain(all[i]->path).fileSystemRepresentation, PATH_MAX);
        strlcpy(new[i].drive, plain(all[i]->root).fileSystemRepresentation, PATH_MAX);
    }
    atomic_store(&gRoots, new);
    atomic_store(&gRootCount, (int)all.count);
}

static const char *after(const char *path, const char *folder) {
    size_t n = strlen(folder);
    return !strncasecmp(path, folder, n) && (!path[n] || path[n] == '/') ? path + n : NULL;
}
static bool protects(const char *path) {
    if (!strncmp(path, "/private/", 9)) path += 8;
    Roots *roots = atomic_load(&gRoots);
    for (int i = 0; i < atomic_load(&gRootCount); i++) {
        if (after(path, roots[i].drive)) return true;
        const char *in = after(path, roots[i].mine), *rest;
        if (!in) continue;
        if (!*in || !strcasecmp(in, "/steamapps")) return true;
        if ((rest = after(in, "/steamapps/common"))) return !*rest || !after(rest, "/Steamworks Shared");
        if ((rest = after(in, "/steamapps/downloading"))) return !*rest || !strstr(rest, "228980");
        if (after(in, "/steamapps/workshop/downloads")) return true;
    }
    return false;
}
// The path as given, and with the links in the folders above it followed; not the last part, which may not be there yet or is a link itself.
static bool refusedAt(int dir, const char *path) {
    if (gOurs || !path || !*path || !atomic_load(&gRootCount)) return false;
    int e = errno;
    char full[PATH_MAX * 2], real[PATH_MAX], base[PATH_MAX];
    if (*path == '/') strlcpy(full, path, sizeof full);
    else {
        if (dir == AT_FDCWD ? !getcwd(full, PATH_MAX) : fcntl(dir, F_GETPATH, full) != 0) { errno = e; return false; }
        strlcat(full, "/", sizeof full);
        strlcat(full, path, sizeof full);
    }
    size_t n = strlen(full);
    while (n > 1 && full[n - 1] == '/') full[--n] = 0;
    bool no = protects(full);
    char *slash = strrchr(full, '/');
    if (!no && slash && slash != full) {
        strlcpy(base, slash + 1, sizeof base);
        if (!strcmp(base, "..") || !strcmp(base, ".")) no = realpath(full, real) && protects(real);
        else {
            *slash = 0;
            if (realpath(full, real)) { strlcpy(full, real, sizeof full); strlcat(full, "/", sizeof full); strlcat(full, base, sizeof full); no = protects(full); }
        }
    }
    errno = e;
    return no;
}
static bool refuses(const char *call, const char *path) {
    if (!refusedAt(AT_FDCWD, path)) return false;
    static _Atomic int said;
    if (atomic_fetch_add(&said, 1) < 200) say([NSString stringWithFormat:@"%s refused: %s", call, path]);
    errno = EROFS;
    return true;
}

static int (*n_open)(const char *, int, ...), (*n_openat)(int, const char *, int, ...);
static FILE *(*n_fopen)(const char *, const char *);
static int (*n_mkstemp)(char *), (*n_mkdir)(const char *, mode_t), (*n_mkfifo)(const char *, mode_t), (*n_unlink)(const char *), (*n_rmdir)(const char *), (*n_remove)(const char *);
static int (*n_rename)(const char *, const char *), (*n_symlink)(const char *, const char *), (*n_link)(const char *, const char *);
static int (*n_copyfile)(const char *, const char *, copyfile_state_t, copyfile_flags_t);
static int (*n_chmod)(const char *, mode_t), (*n_lchmod)(const char *, mode_t), (*n_chown)(const char *, uid_t, gid_t), (*n_utime)(const char *, const struct utimbuf *);
static int (*n_utimes)(const char *, const struct timeval *), (*n_removexattr)(const char *, const char *, int);
static int (*n_setxattr)(const char *, const char *, const void *, size_t, uint32_t, int);

static int (*n_stat)(const char *, struct stat *), (*n_lstat)(const char *, struct stat *);

static bool writes(int flags) { return (flags & O_ACCMODE) != O_RDONLY || (flags & (O_CREAT | O_TRUNC)); }
static int g_open(const char *p, int f, ...) {
    va_list ap; va_start(ap, f); int m = (f & O_CREAT) ? va_arg(ap, int) : 0; va_end(ap);
    return writes(f) && refuses("open", p) ? -1 : n_open(p, f, m);
}
static int g_openat(int d, const char *p, int f, ...) {
    va_list ap; va_start(ap, f); int m = (f & O_CREAT) ? va_arg(ap, int) : 0; va_end(ap);
    if (writes(f) && refusedAt(d, p)) { say([NSString stringWithFormat:@"openat refused: %s", p]); errno = EROFS; return -1; }
    return n_openat(d, p, f, m);
}
static FILE *g_fopen(const char *p, const char *m) { return m && strpbrk(m, "wa+x") && refuses("fopen", p) ? NULL : n_fopen(p, m); }
static int g_mkdir(const char *p, mode_t m) {
    struct stat info;
    return stat(p, &info) && refuses("mkdir", p) ? -1 : n_mkdir(p, m);     // one that is there: "exists", as ever
}
static int g_mkstemp(char *p) { return refuses("mkstemp", p) ? -1 : n_mkstemp(p); }
static int g_mkfifo(const char *p, mode_t m) { return refuses("mkfifo", p) ? -1 : n_mkfifo(p, m); }
static int g_unlink(const char *p) { return refuses("unlink", p) ? -1 : n_unlink(p); }
static int g_rmdir(const char *p) { return refuses("rmdir", p) ? -1 : n_rmdir(p); }
static int g_remove(const char *p) { return refuses("remove", p) ? -1 : n_remove(p); }
static int g_rename(const char *a, const char *b) { return refuses("rename", a) || refuses("rename to", b) ? -1 : n_rename(a, b); }
static int g_symlink(const char *to, const char *p) { return refuses("symlink", p) ? -1 : n_symlink(to, p); }
static int g_link(const char *a, const char *b) { return refuses("link", a) || refuses("link to", b) ? -1 : n_link(a, b); }
static int g_copyfile(const char *a, const char *b, copyfile_state_t s, copyfile_flags_t f) {
    return refuses("copyfile", b) || ((f & (COPYFILE_MOVE | COPYFILE_UNLINK)) && refuses("copyfile from", a)) ? -1 : n_copyfile(a, b, s, f);
}
#define SKIPPED(p) refusedAt(AT_FDCWD, p) ? 0 :
static int g_chmod(const char *p, mode_t m) { return SKIPPED(p) n_chmod(p, m); }
static int g_lchmod(const char *p, mode_t m) { return SKIPPED(p) n_lchmod(p, m); }
static int g_chown(const char *p, uid_t u, gid_t g) { return SKIPPED(p) n_chown(p, u, g); }
static int g_utime(const char *p, const struct utimbuf *t) { return SKIPPED(p) n_utime(p, t); }
static int g_utimes(const char *p, const struct timeval *t) { return SKIPPED(p) n_utimes(p, t); }
static int g_removexattr(const char *p, const char *name, int o) { return SKIPPED(p) n_removexattr(p, name, o); }
static int g_setxattr(const char *p, const char *name, const void *v, size_t n, uint32_t at, int o) { return SKIPPED(p) n_setxattr(p, name, v, n, at, o); }

// Steam looks for a game's program right before it starts it, and gives up ("missing executable", then its files count as missing)
// before MacShack is asked. The drive can have dropped out since Steam's start (iPad, 2026-12-26: Hollow Knight, 10 s after Go
// Mecha Ball ended): then it is opened again. 1: look again; 0: the path is none of these; -1: the drive is away.
static int cameBack(const char *call, const char *path) {
    if (gOurs || !path || *path != '/' || !atomic_load(&gRootCount)) return 0;
    int e = errno, answer = 0;
    @autoreleasepool {
        NSString *asked = @(path);
        for (ShackSteamDriveLibrary *one in asked ? gReady : nil) {
            NSArray *parts = [below(asked, one->path).lowercaseString componentsSeparatedByString:@"/"];     // "", steamapps, common, game, …
            if (parts.count < 5 || ![parts[1] isEqual:@"steamapps"] || ![parts[2] isEqual:@"common"] || [parts[3] isEqual:kSharedFolder.lowercaseString]) continue;
            static NSObject *turn;
            static dispatch_once_t once;
            dispatch_once(&once, ^{ turn = [NSObject new]; });
            @synchronized (turn) {
                static uint64_t gone;     // Steam asks for many files in a row
                struct stat info;
                NSString *was = one->root;
                if (!n_stat([was stringByAppendingPathComponent:@"steamapps"].fileSystemRepresentation, &info)) { answer = 1; break; }     // there, or another thread just opened it
                int why = errno;
                uint64_t now = clock_gettime_nsec_np(CLOCK_MONOTONIC);
                if (gone && now - gone < NSEC_PER_SEC) { answer = -1; break; }
                NSString *root = reopen(one);
                gone = root ? 0 : clock_gettime_nsec_np(CLOCK_MONOTONIC);
                answer = root ? 1 : -1;
                static _Atomic int said;
                if (atomic_fetch_add(&said, 1) < 50)
                    say([NSString stringWithFormat:@"the drive had dropped out (%s: %s; its folder: %s), %@: %s", call, strerror(e), strerror(why),
                         !root ? @"and can't be opened" : [root isEqual:was] ? @"opened again at the same path" : [@"opened again at " stringByAppendingString:root], path]);
            }
            break;
        }
    }
    errno = e;
    return answer;
}
static int g_stat(const char *p, struct stat *b) { int r = n_stat(p, b); return r && cameBack("stat", p) > 0 ? n_stat(p, b) : r; }
static int g_lstat(const char *p, struct stat *b) {
    int r = n_lstat(p, b), back = r ? cameBack("lstat", p) : 0;
    if (back > 0) return n_lstat(p, b);
    const char *dot = back < 0 ? strrchr(p, '.') : NULL;
    bool app = dot && !strcasecmp(dot, ".app");
    if (!app && !(dot && !strcasecmp(dot, ".exe"))) return r;
    // A program on a drive that is away: "there", so that the start goes on to ShackSteamDriveResolve, which tells the user to plug it in.
    memset(b, 0, sizeof *b);
    b->st_mode = app ? S_IFDIR | 0755 : S_IFREG | 0755;
    b->st_nlink = 1;
    return 0;
}

#define HOOK(name) {#name, g_##name, (void **)&n_##name}
static struct rebinding kGuards[] = {
    HOOK(open), {"open$NOCANCEL", g_open, NULL}, HOOK(openat), HOOK(fopen), {"fopen$DARWIN_EXTSN", g_fopen, NULL}, HOOK(mkdir), HOOK(mkstemp), HOOK(mkfifo), HOOK(unlink), HOOK(rmdir), HOOK(remove),
    HOOK(rename), HOOK(symlink), HOOK(link), HOOK(copyfile), HOOK(chmod), HOOK(lchmod), HOOK(chown), HOOK(utime), HOOK(utimes), HOOK(removexattr), HOOK(setxattr),
    HOOK(stat), HOOK(lstat),
};
enum { kGuardCount = sizeof kGuards / sizeof *kGuards };

NSArray<NSString *> *ShackSteamDriveGuarded(void) {
    NSMutableArray *all = [NSMutableArray array];
    for (int i = 0; i < kGuardCount; i++) [all addObject:@(kGuards[i].name)];
    return all;
}

void ShackSteamDriveGuard(void *(*next)(const char *)) {
    if (!gReady.count) return;
    guardRoots();
    struct rebinding r[kGuardCount];
    memcpy(r, kGuards, sizeof r);
    for (int i = 0; i < kGuardCount; i++) {     // from dlsym, not fishhook, which fills only what an image loaded now imports (ShackHooks.m)
        if (r[i].replaced) *r[i].replaced = (next ? next(r[i].name) : NULL) ?: dlsym(RTLD_DEFAULT, r[i].name);
        r[i].replaced = NULL;
    }
    rebind_symbols(r, kGuardCount);     // every image, and those loaded later (Steam's own)
}
