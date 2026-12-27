// Mac check for host/ShackSteamDrive.m: a Steam library on an external drive for MacShack's Steam, on a made-up library in a
// temporary folder (ShackDrive is a stand-in). Then, if this Mac has Steam, that the guard covers every call its binaries change
// files with (they are only read).
// clang -fobjc-arc -Ihost host/ShackSteamDrive.m host/ShackSteamPlay.m host/vendor/fishhook.c host/probe/test_steam_drive.m -framework Foundation -o /tmp/t && /tmp/t
// Expect `steam drive ok`.
#import "ShackSteamDrive.h"
#import "ShackSteamPlay.h"
#import "ShackDrive.h"
#include <copyfile.h>
#include <fcntl.h>
#include <stdio.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <unistd.h>
#define CHECK(x, ...) do { if (!(x)) { fprintf(stderr, "FAIL %d: %s %s\n", __LINE__, #x, [NSString stringWithFormat:@"" __VA_ARGS__].UTF8String); exit(1); } } while (0)

static NSURL *gDrive;       // where the folder is; nil: away
static double gHang;
#pragma clang diagnostic ignored "-Wincomplete-implementation"
@implementation ShackDrive
+ (NSURL *)openLibrary:(NSString *)library inGroup:(NSURL *)group play:(BOOL)play error:(NSError **)error {
    if ([library isEqual:@"slow"]) [NSThread sleepForTimeInterval:gHang];
    return [library isEqual:@"one"] ? gDrive : nil;
}
@end

static NSFileManager *fm;
static NSString *root;
static void put(NSString *path, NSUInteger bytes) {
    path = [root stringByAppendingPathComponent:path];
    [fm createDirectoryAtPath:path.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:NULL];
    CHECK([[NSMutableData dataWithLength:bytes] writeToFile:path atomically:NO], @"%@", path);
}
static void text(NSString *path, NSString *s) {
    put(path, 0);
    CHECK([s writeToFile:[root stringByAppendingPathComponent:path] atomically:NO encoding:NSUTF8StringEncoding error:NULL]);
}
static void game(int app, NSString *name, NSString *folder, int flags, int build, int target, long long download, long long size) {
    text([NSString stringWithFormat:@"ssd/Lib/steamapps/appmanifest_%d.acf", app], [NSString stringWithFormat:
        @"\"AppState\"\n{\n\t\"appid\"\t\t\"%d\"\n\t\"name\"\t\t\"%@\"\n\t\"StateFlags\"\t\t\"%d\"\n\t\"installdir\"\t\t\"%@\"\n\t\"LastPlayed\"\t\t\"5\"\n\t\"SizeOnDisk\"\t\t\"%lld\"\n\t\"buildid\"\t\t\"%d\"\n"
         "\t\"BytesToDownload\"\t\t\"%lld\"\n\t\"AutoUpdateBehavior\"\t\t\"0\"\n\t\"TargetBuildID\"\t\t\"%d\"\n\t\"InstalledDepots\"\n\t{\n\t\t\"%d\"\n\t\t{\n\t\t\t\"manifest\"\t\t\"77\"\n\t\t\t\"size\"\t\t\"%lld\"\n\t\t}\n\t}\n}\n",
        app, name, flags, folder, size, build, download, target, app + 1, size]);
}
// Every file and folder of the drive: its kind, size, dates and mode
static NSDictionary *state(NSString *at) {
    NSMutableDictionary *all = [NSMutableDictionary dictionary];
    for (NSString *name in [@[@""] arrayByAddingObjectsFromArray:[fm subpathsOfDirectoryAtPath:at error:NULL]]) {
        struct stat s;
        CHECK(!lstat([at stringByAppendingPathComponent:name].fileSystemRepresentation, &s));
        all[name] = [NSString stringWithFormat:@"%o %lld %ld.%ld %ld.%ld %llu", s.st_mode, s.st_size, s.st_mtimespec.tv_sec, s.st_mtimespec.tv_nsec, s.st_ctimespec.tv_sec, s.st_ctimespec.tv_nsec, s.st_ino];
    }
    return all;
}
static NSString *read_(NSString *path) { return [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:NULL]; }

int main(void) {
    @autoreleasepool {
        fm = NSFileManager.defaultManager;
        char temp[] = "/tmp/steam-drive.XXXXXX";
        root = @(mkdtemp(temp));
        gDrive = [NSURL fileURLWithPath:[root stringByAppendingPathComponent:@"ssd"] isDirectory:YES];
        NSURL *group = [NSURL fileURLWithPath:[root stringByAppendingPathComponent:@"group"] isDirectory:YES], *backup = [NSURL fileURLWithPath:[root stringByAppendingPathComponent:@"backup"] isDirectory:YES],
              *log = [NSURL fileURLWithPath:[root stringByAppendingPathComponent:@"log.txt"]];
        NSString *steam = [root stringByAppendingPathComponent:@"steam"];
        NSString *common = @"ssd/Lib/steamapps/common/";
        put([common stringByAppendingString:@"Knight/Knight.app/Contents/MacOS/Knight"], 1000);
        put([common stringByAppendingString:@"Knight/Knight.app/Contents/Resources/helper.exe"], 10);  // inside an app: still a Mac game
        put([common stringByAppendingString:@"Bare/Contents/MacOS/Bare"], 1000);                       // the bundle itself
        put([common stringByAppendingString:@"Doom/bin/Doom.exe"], 1000);
        put([common stringByAppendingString:@"Both/Both.exe"], 500); put([common stringByAppendingString:@"Both/Both.app/Contents/MacOS/Both"], 500);
        put([common stringByAppendingString:@"Some/Some.exe"], 100);
        for (NSString *name in @[@"Newer", @"Half", @"Here"]) put([common stringByAppendingFormat:@"%@/a.exe", name], 1000);
        game(100, @"Knight", @"Knight", 4, 7, 7, 123, 1000);        // to download: what it once was
        game(110, @"Bare", @"Bare", 4, 7, 0, 0, 1000);
        game(120, @"Doom", @"Doom", 6, 7, 7, 0, 1000);              // an update with nothing to load
        game(130, @"Both", @"Both", 4, 7, 7, 0, 1000);
        game(140, @"Some", @"Some", 4, 7, 7, 0, 1000);
        game(150, @"Gone", @"Gone", 4, 7, 7, 0, 160000000000);      // the manifest without the files
        game(160, @"Newer", @"Newer", 6, 7, 8, 50, 1000);
        game(170, @"Half", @"Half", 1026, 0, 8, 50, 1000);
        game(180, @"Here", @"Here", 4, 7, 7, 0, 1000);
        game(190, @"Up", @"../..", 4, 7, 7, 0, 0);
        text(@"ssd/Lib/steamapps/appmanifest_195.acf", @"broken");
        text(@"ssd/Lib/libraryfolder.vdf", @"\"libraryfolder\"\n{\n\t\"contentid\"\t\t\"1\"\n}\n");
        put(@"ssd/Lib/steamapps/compatdata/120/pfx/system.reg", 10);
        put(@"ssd/Deep/More/steamapps/common/x", 1);
        text(@"steam/steamapps/appmanifest_180.acf", @"installed here");
        NSString *folders = [NSString stringWithFormat:@"\"libraryfolders\"\n{\n\t\"0\"\n\t{\n\t\t\"path\"\t\t\"%@\"\n\t}\n}\n", steam];
        text(@"steam/steamapps/libraryfolders.vdf", folders); text(@"steam/config/libraryfolders.vdf", folders);
        text(@"steam/config/config.vdf", @"\"InstallConfigStore\"\n{\n\t\"Software\"\n\t{\n\t\t\"Valve\"\n\t\t{\n\t\t\t\"Steam\"\n\t\t\t{\n\t\t\t\t\"CompatToolMapping\"\n\t\t\t\t{\n"
              "\t\t\t\t\t\"0\"\n\t\t\t\t\t{\n\t\t\t\t\t\t\"name\"\t\t\"macshack_proton\"\n\t\t\t\t\t}\n\t\t\t\t\t\"100\"\n\t\t\t\t\t{\n\t\t\t\t\t\t\"name\"\t\t\"macshack_proton\"\n\t\t\t\t\t}\n\t\t\t\t}\n\t\t\t}\n\t\t}\n\t}\n}\n");
        NSDictionary *before = state(gDrive.path);

        // Which are there
        CHECK([ShackSteamDriveFind(gDrive) isEqual:@[@"Lib"]], @"%@", ShackSteamDriveFind(gDrive));
        CHECK([ShackSteamDriveFind([gDrive URLByAppendingPathComponent:@"Lib"]) isEqual:@[@""]]);
        NSMutableDictionary *left = [NSMutableDictionary dictionary], *windows = [NSMutableDictionary dictionary];
        NSSet *installed = ShackSteamDriveInstalled(steam, group);
        for (ShackSteamDriveGame *g in ShackSteamDriveLook([gDrive URLByAppendingPathComponent:@"Lib"], installed, nil)) { left[g.app] = g.left ?: @""; windows[g.app] = @(g.windows); }
        NSDictionary *want = @{@"100": @"", @"110": @"", @"120": @"", @"130": @"both Mac and Windows", @"140": @"only 0.0 GB of its", @"150": @"aren't on the drive (160.0 GB)", @"160": @"needs an update",
                               @"170": @"isn't finished", @"180": @"installed on this device already", @"190": @"can't be read", @"195": @"can't be read"};
        CHECK(left.count == want.count, @"%@", left);
        for (NSString *app in want) CHECK([want[app] length] ? [left[app] containsString:want[app]] : ![left[app] length], @"%@: %@", app, left[app]);
        CHECK(![windows[@"100"] boolValue] && ![windows[@"110"] boolValue] && [windows[@"120"] boolValue]);
        for (ShackSteamDriveGame *g in ShackSteamDriveLook([gDrive URLByAppendingPathComponent:@"Lib"], installed, @"no engine")) if ([g.app isEqual:@"120"]) CHECK([g.left isEqual:@"no engine"]);

        // Connected
        NSArray *(^prepare)(NSArray *, double) = ^(NSArray *places, double seconds) { return ShackSteamDrivePrepare(places, group, steam, backup, log, nil, seconds); };
        CHECK(!prepare(@[@"one/Lib"], 10).count);
        ShackSteamDriveSetup(steam, group, YES);
        NSString *mine = [group.path stringByAppendingPathComponent:@"SteamDrive/one-Lib"], *apps = [mine stringByAppendingPathComponent:@"steamapps"];
        NSArray *(^made)(void) = ^{ return [[[fm contentsOfDirectoryAtPath:apps error:NULL] filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"SELF ENDSWITH '.acf'"]] sortedArrayUsingSelector:@selector(compare:)]; };
        CHECK(([made() isEqual:@[@"appmanifest_100.acf", @"appmanifest_110.acf", @"appmanifest_120.acf"]]), @"%@", made());
        NSString *doom = read_([apps stringByAppendingPathComponent:@"appmanifest_120.acf"]);
        for (NSString *line in @[@"\t\"StateFlags\"\t\t\"4\"\n", @"\t\"AutoUpdateBehavior\"\t\t\"1\"\n", @"\t\"TargetBuildID\"\t\t\"7\"\n", @"\t\"ScheduledAutoUpdate\"\t\t\"0\"\n", @"\t\t\t\"manifest\"\t\t\"77\"\n"])
            CHECK([doom componentsSeparatedByString:line].count == 2, @"%@ in %@", line, doom);
        CHECK([read_([apps stringByAppendingPathComponent:@"appmanifest_100.acf"]) containsString:@"\t\"BytesToDownload\"\t\t\"0\"\n"]);
        CHECK([[fm destinationOfSymbolicLinkAtPath:[apps stringByAppendingPathComponent:@"common/Knight"] error:NULL] isEqual:[gDrive.path stringByAppendingPathComponent:@"Lib/steamapps/common/Knight"]]);
        CHECK(![fm contentsOfDirectoryAtPath:[apps stringByAppendingPathComponent:@"compatdata"] error:NULL].count, @"C: drives are this device's own");
        for (NSString *file in @[@"steamapps/libraryfolders.vdf", @"config/libraryfolders.vdf"]) {
            NSString *now = read_([steam stringByAppendingPathComponent:file]);
            CHECK([now componentsSeparatedByString:mine].count == 2 && [now containsString:steam] && ![now containsString:@"/ssd"], @"%@", now);
        }
        NSString *config = read_([steam stringByAppendingPathComponent:@"config/config.vdf"]);
        CHECK([config componentsSeparatedByString:@"macshack_proton"].count == 3 && [config containsString:@"\"120\""] && ![config containsString:@"\"100\""] && [config containsString:@"\"0\""], @"%@", config);
        CHECK([config componentsSeparatedByString:@"{"].count == [config componentsSeparatedByString:@"}"].count);
        NSString *first = [backup.path stringByAppendingPathComponent:@"one-Lib/first"];
        for (NSString *name in @[@"appmanifest_150.acf", @"libraryfolder.vdf"]) CHECK([fm fileExistsAtPath:[first stringByAppendingPathComponent:name]]);
        CHECK([fm contentsEqualAtPath:[first stringByAppendingPathComponent:@"appmanifest_120.acf"] andPath:[gDrive.path stringByAppendingPathComponent:@"Lib/steamapps/appmanifest_120.acf"]]);
        CHECK([read_(log.path) containsString:@"150 Gone: left out"] && [read_(log.path) containsString:@"121:77"], @"%@", read_(log.path));
        CHECK([state(gDrive.path) isEqual:before], @"connecting changes nothing on the drive");

        // Again, with what Steam did to its own; the tool the player chose stays
        text(@"group/SteamDrive/one-Lib/steamapps/appmanifest_100.acf", [read_([apps stringByAppendingPathComponent:@"appmanifest_100.acf"]) stringByReplacingOccurrencesOfString:@"\"LastPlayed\"\t\t\"5\"" withString:@"\"LastPlayed\"\t\t\"9\""]);
        CHECK([ShackSteamDriveReport() containsString:@"unchanged"]);
        [config = [config stringByReplacingOccurrencesOfString:@"\t\"name\"\t\t\"macshack_proton\"\n\t\t\t\t\t\t\"config\"" withString:@"\t\"name\"\t\t\"macshack_proton_d3dm\"\n\t\t\t\t\t\t\"config\""] writeToFile:[steam stringByAppendingPathComponent:@"config/config.vdf"] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        put(@"group/SteamDrive/one-Lib/steamapps/compatdata/120/pfx/save", 3);
        CHECK(!prepare(@[@"one/Lib"], 10).count);
        ShackSteamDriveSetup(steam, group, YES);
        CHECK([read_([apps stringByAppendingPathComponent:@"appmanifest_100.acf"]) containsString:@"\"LastPlayed\"\t\t\"9\""]);
        CHECK([config containsString:@"_d3dm"] && [read_([steam stringByAppendingPathComponent:@"config/config.vdf"]) isEqual:config]);
        CHECK([fm fileExistsAtPath:[apps stringByAppendingPathComponent:@"compatdata/120/pfx/save"]], @"saves stay");
        CHECK([read_([steam stringByAppendingPathComponent:@"steamapps/libraryfolders.vdf"]) componentsSeparatedByString:mine].count == 2);
        // Without Steam Play: the Mac ones
        ShackSteamDriveSetup(steam, group, NO);
        CHECK(([made() isEqual:@[@"appmanifest_100.acf", @"appmanifest_110.acf"]]) && ![fm fileExistsAtPath:[apps stringByAppendingPathComponent:@"common/Doom"]]);

        // Not there, or it hangs: out of Steam's list, nothing lost
        NSURL *there = gDrive;
        gDrive = nil;
        CHECK([[prepare(@[@"one/Lib"], 10) firstObject] containsString:@"Lib: its external drive isn't plugged in"]);
        ShackSteamDriveSetup(steam, group, YES);
        CHECK([read_([steam stringByAppendingPathComponent:@"steamapps/libraryfolders.vdf"]) isEqual:folders] && [read_([steam stringByAppendingPathComponent:@"config/libraryfolders.vdf"]) isEqual:folders]);
        CHECK([fm fileExistsAtPath:[apps stringByAppendingPathComponent:@"compatdata/120/pfx/save"]]);
        gDrive = there;
        gHang = 3;
        NSDate *start = NSDate.date;
        NSArray *said = prepare(@[@"one/Lib", @"slow/Lib"], 1);
        CHECK(-start.timeIntervalSinceNow < 2 && said.count == 1 && [said[0] containsString:@"doesn't answer"], @"%@", said);
        ShackSteamDriveSetup(steam, group, YES);
        CHECK(made().count == 3 && [read_([steam stringByAppendingPathComponent:@"steamapps/libraryfolders.vdf"]) containsString:mine]);

        // The listed folder is the library itself
        gDrive = [there URLByAppendingPathComponent:@"Lib" isDirectory:YES];
        CHECK(!prepare(@[@"one/"], 10).count);
        ShackSteamDriveSetup(steam, group, YES);
        NSString *own = [group.path stringByAppendingPathComponent:@"SteamDrive/one-library"], *itsLibrary = nil, *itsPlace = nil, *no = nil,
                 *list = read_([steam stringByAppendingPathComponent:@"steamapps/libraryfolders.vdf"]);
        CHECK([list containsString:own] && ![list containsString:mine], @"%@", list);
        CHECK([ShackSteamDriveResolve([own stringByAppendingPathComponent:@"steamapps/common/Doom/bin/Doom.exe"], &itsLibrary, &itsPlace, &no) isEqual:[gDrive.path stringByAppendingPathComponent:@"steamapps/common/Doom/bin/Doom.exe"]] &&
              [itsLibrary isEqual:@"one"] && [itsPlace isEqual:@"one/steamapps/common/Doom/bin/Doom.exe"], @"%@ %@", itsPlace, no);
        gDrive = nil;
        CHECK([[prepare(@[@"one/"], 10) firstObject] hasPrefix:@"Its Steam library: its external drive isn't plugged in"]);
        gDrive = there;
        CHECK(!prepare(@[@"one/Lib"], 10).count);
        ShackSteamDriveSetup(steam, group, YES);

        // A game Steam starts: where it is on the drive, also after the drive came back at another path
        NSString *library = nil, *place = nil, *why = nil, *exe = [apps stringByAppendingPathComponent:@"common/Doom/bin/Doom.exe"];
        CHECK([ShackSteamDriveResolve(exe, &library, &place, &why) isEqual:[gDrive.path stringByAppendingPathComponent:@"Lib/steamapps/common/Doom/bin/Doom.exe"]] && [library isEqual:@"one"] &&
              [place isEqual:@"one/Lib/steamapps/common/Doom/bin/Doom.exe"], @"%@ %@", library, place);
        CHECK([ShackSteamDriveResolve([steam stringByAppendingString:@"/steamapps/common/X/X"], &library, &place, &why) hasPrefix:steam] && !library);
        before = state(gDrive.path);
        CHECK(!rename([root stringByAppendingPathComponent:@"ssd"].fileSystemRepresentation, [root stringByAppendingPathComponent:@"ssd 2"].fileSystemRepresentation));
        gDrive = nil;
        CHECK(!ShackSteamDriveResolve(exe, &library, NULL, &why) && [why containsString:@"isn't plugged in"]);
        gDrive = [NSURL fileURLWithPath:[root stringByAppendingPathComponent:@"ssd 2"] isDirectory:YES];
        CHECK([ShackSteamDriveResolve(exe, &library, NULL, &why) isEqual:[gDrive.path stringByAppendingPathComponent:@"Lib/steamapps/common/Doom/bin/Doom.exe"]] && [fm fileExistsAtPath:exe]);
        CHECK(!ShackSteamDriveResolve([apps stringByAppendingPathComponent:@"common/Doom/no.exe"], &library, NULL, &why) && [why containsString:@"any more"]);

        // The guard, on this program's own calls
        ShackSteamDriveGuard(NULL);
        before = state(gDrive.path);
        NSDictionary *links = state([apps stringByAppendingPathComponent:@"common"]);
        const char *outside = [root stringByAppendingPathComponent:@"outside"].fileSystemRepresentation;
        close(open(outside, O_CREAT | O_WRONLY, 0644));
        for (NSString *at in @[[apps stringByAppendingPathComponent:@"common/Doom"], [gDrive.path stringByAppendingPathComponent:@"Lib/steamapps/common/Doom"],
                               [@"/private" stringByAppendingString:[apps stringByAppendingPathComponent:@"common/doom"]], [apps stringByAppendingPathComponent:@"compatdata/../common/Doom"]]) {
            const char *file = [at stringByAppendingPathComponent:@"bin/Doom.exe"].fileSystemRepresentation, *new = [at stringByAppendingPathComponent:@"new"].fileSystemRepresentation,
                       *bin = [at stringByAppendingPathComponent:@"bin"].fileSystemRepresentation, *self = at.fileSystemRepresentation;
#define REFUSED(call) do { errno = 0; CHECK((call) && errno == EROFS, @"(%s)", strerror(errno)); } while (0)
            REFUSED(open(file, O_RDWR) < 0); REFUSED(open(file, O_RDONLY | O_TRUNC) < 0); REFUSED(open(new, O_CREAT | O_WRONLY, 0644) < 0);
            REFUSED(!fopen(file, "r+")); REFUSED(!fopen(new, "wb")); REFUSED(!fopen(file, "a"));
            REFUSED(unlink(file)); REFUSED(remove(file)); REFUSED(rmdir(bin)); REFUSED(mkdir(new, 0755)); REFUSED(rename(file, outside)); REFUSED(rename(outside, new)); REFUSED(symlink(outside, new)); REFUSED(link(file, outside));
            REFUSED(link(outside, new)); REFUSED(copyfile(outside, new, NULL, COPYFILE_ALL)); REFUSED(unlink(self)); REFUSED(remove(self)); REFUSED(rename(self, outside));
            CHECK(!chmod(file, 0600) && !utimes(file, NULL));       // skipped
            int dir = open(self, O_RDONLY | O_DIRECTORY);
            CHECK(dir >= 0);
            REFUSED(openat(dir, "new", O_CREAT | O_WRONLY, 0644) < 0);
            CHECK(!fchdir(dir));
            REFUSED(open("new", O_CREAT | O_WRONLY, 0644) < 0); REFUSED(unlink("bin/Doom.exe"));
            close(dir);
            CHECK(!chdir("/"));
            FILE *f = fopen(file, "rb");
            int fd = open(file, O_RDONLY);
            CHECK(f && fd >= 0, @"reading goes on");
            fclose(f); close(fd);
            CHECK(mkdir(bin, 0755) && errno == EEXIST);
        }
        REFUSED(mkdir([apps stringByAppendingPathComponent:@"downloading/150"].fileSystemRepresentation, 0755));
        REFUSED(mkdir([apps stringByAppendingPathComponent:@"common/Gone"].fileSystemRepresentation, 0755));
        CHECK([state(gDrive.path) isEqual:before] && [state([apps stringByAppendingPathComponent:@"common"]) isEqual:links], @"nothing changed");
        // What Steam must still do: its manifests, C: drives, shaders and everything outside
        const char *manifest = [apps stringByAppendingPathComponent:@"appmanifest_100.acf"].fileSystemRepresentation, *tmp = [apps stringByAppendingPathComponent:@"appmanifest_100.acf.tmp"].fileSystemRepresentation;
        FILE *f = fopen(tmp, "w");
        CHECK(f && !fclose(f) && !rename(tmp, manifest));
        CHECK(!mkdir([apps stringByAppendingPathComponent:@"compatdata/100"].fileSystemRepresentation, 0755) && !mkdir([apps stringByAppendingPathComponent:@"shadercache"].fileSystemRepresentation, 0755) && !unlink(outside));
        CHECK([ShackSteamDriveReport() containsString:@"IS state (null)"], @"a changed manifest is told: %@", ShackSteamDriveReport());

        // The drive drops out under a running Steam, which then looks for a game's program: opened again, wherever it is now
        struct stat info;
        const char *program = exe.fileSystemRepresentation, *app = [apps stringByAppendingPathComponent:@"common/Knight/Knight.app"].fileSystemRepresentation,
                   *data = [apps stringByAppendingPathComponent:@"common/Doom/bin/no.dat"].fileSystemRepresentation;
        CHECK(lstat([apps stringByAppendingPathComponent:@"common/Doom/no.exe"].fileSystemRepresentation, &info) && errno == ENOENT, @"a missing file stays missing");
        NSURL *second = gDrive, *third = [NSURL fileURLWithPath:[root stringByAppendingPathComponent:@"ssd 3"] isDirectory:YES];
        CHECK(!rename(second.fileSystemRepresentation, third.fileSystemRepresentation));
        gDrive = third;
        CHECK(!lstat(program, &info) && S_ISREG(info.st_mode) && info.st_ino && [[fm destinationOfSymbolicLinkAtPath:[apps stringByAppendingPathComponent:@"common/Doom"] error:NULL] hasPrefix:third.path]);
        CHECK(!lstat(app, &info) && S_ISDIR(info.st_mode) && info.st_ino);
        REFUSED(unlink([gDrive.path stringByAppendingPathComponent:@"Lib/steamapps/common/Doom/bin/Doom.exe"].fileSystemRepresentation));
        // Away for good: its programs count as there, so that the start gets as far as MacShack's own words; nothing else does
        CHECK(!rename(third.fileSystemRepresentation, second.fileSystemRepresentation));
        gDrive = nil;
        CHECK(!lstat(program, &info) && S_ISREG(info.st_mode) && !info.st_ino && !lstat(app, &info) && S_ISDIR(info.st_mode));
        CHECK(lstat(data, &info) && errno == ENOENT && stat(program, &info) && errno == ENOENT && lstat([steam stringByAppendingPathComponent:@"no.exe"].fileSystemRepresentation, &info));
        CHECK(!ShackSteamDriveResolve(exe, &library, NULL, &why) && [why containsString:@"isn't plugged in"]);
        [NSThread sleepForTimeInterval:1.1];     // it asks for the drive once a second at most
        gDrive = second;
        CHECK(!stat(program, &info) && info.st_ino && [read_(log.path) containsString:@"can't be opened"] && [read_(log.path) containsString:@"opened again at"]);

        // Steam's own binaries call nothing else that changes a file by its path. (By an open file: that was opened for it.)
        NSString *macos = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS"];
        NSSet *guarded = [NSSet setWithArray:ShackSteamDriveGuarded()];
        NSArray *changes = [@"open open$NOCANCEL openat openat$NOCANCEL open_dprotected_np openat_dprotected_np guarded_open_np creat fopen fopen$DARWIN_EXTSN freopen freopen$DARWIN_EXTSN rename renameat renamex_np renameatx_np unlink unlinkat remove "
            "rmdir mkdir mkdirat mkpath_np mkfifo mkfifoat mknod mknodat mkstemp mkstemps mkostemp mkdtemp truncate chmod fchmodat lchmod chown lchown fchownat utime utimes lutimes utimensat futimesat symlink symlinkat link linkat clonefile clonefileat fclonefileat copyfile "
            "exchangedata setxattr removexattr removefile removefileat setattrlist setattrlistat chflags lchflags chflagsat acl_set_file syscall __syscall" componentsSeparatedByString:@" "];
        int looked = 0;
        for (NSString *name in [fm contentsOfDirectoryAtPath:macos error:NULL] ?: @[]) {
            if (![name.pathExtension isEqual:@"dylib"] && ![name isEqual:@"steam_osx"]) continue;
            FILE *nm = popen([NSString stringWithFormat:@"nm -arch arm64 -u '%@' 2>/dev/null", [macos stringByAppendingPathComponent:name]].UTF8String, "r");
            char line[4096];
            NSMutableSet *uses = [NSMutableSet set];
            while (fgets(line, sizeof line, nm)) [uses addObject:[[@(line) ?: @"" stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] stringByReplacingOccurrencesOfString:@"_" withString:@"" options:NSAnchoredSearch range:NSMakeRange(0, 1)]];
            pclose(nm);
            for (NSString *call in changes) if ([uses containsObject:call]) CHECK([guarded containsObject:call], @"%@ uses %@", name, call);
            looked++;
        }
        [fm removeItemAtPath:root error:NULL];
        printf("steam drive ok%s\n", looked ? "" : " (no Steam on this Mac: its binaries were not looked at)");
    }
    return 0;
}
