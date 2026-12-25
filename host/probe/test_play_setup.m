// Mac check of MacShack Play's setup steps for Heroic's games (play/PlaySetup.m): a macshack-setup.json as the kit
// writes it (heroic-kit/shell/wine.ts) with a `reg add`, a GOG installer step and a key-only `reg add`, plus a step done
// and one that failed before, gives three engine requests in order, each with the game's prefix: the registry as .reg
// text for regedit, the installer by its Windows path (the shared home's link) with its Z:\ install folder mapped to the
// game's link and its folder as the working folder; the steps already tried are skipped, and a path that maps nowhere
// fails its step. The script runs the steps in order, each one's status into a file, then the game from its folder.
// The script keeps a log (each step's command line, output, exit status; the game's start and end) and marks each step
// as begun. The results go back: a step that worked leaves the file; one that failed, one that began and never ended
// (it took the session down) and one never reached all stay with "done": false, so the next launch starts the game;
// all worked leaves []. A step queued before the kit skipped GOG's redistributables (ISI's script interpreter) is
// skipped and leaves the file. The engine's 120 s first-frame deadline starts once the steps are over.
// A finger or the mouse on the picture lands where the picture shows it: in the client area of a game that runs in a
// window, over the whole Windows screen otherwise, never beside the screen. Of a program's windows the one with the 3D
// picture is found also when only its size tells (OpenGL, a picture in a child window); a launcher left open goes off the
// picture after 3 s and is back for a message box and once the game is over; a message box is never taken for the game's.
//   clang -fobjc-arc -Iplay play/PlaySetup.m host/probe/test_play_setup.m -framework Foundation -o /tmp/t && /tmp/t
// expect `play setup ok`.
#import <sys/stat.h>
#import <unistd.h>
#import "PlaySetup.h"

static void check(BOOL ok, NSString *what) {
    if (!ok) { fprintf(stderr, "FAIL: %s\n", what.UTF8String); exit(1); }
}

static NSArray *readJSON(NSString *path) {
    NSData *data = [NSData dataWithContentsOfFile:path];
    return data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
}

static void writeJSON(id value, NSString *path) {
    check([[NSJSONSerialization dataWithJSONObject:value options:0 error:nil] writeToFile:path atomically:YES], @"write the setup file");
}

// Made-up windows as the engine counts them, and one look at them a quarter of a second after the last.
#define WINDOW(id, width, height, ...) {.hwnd = id, .w = width, .h = height, .visible = 1, __VA_ARGS__}
#define PLAIN(id, width, height) WINDOW(id, width, height, .painted = 1)
#define LOOK(drew, width, height, ...) ({ const struct PlayWindow list[] = {__VA_ARGS__}; look(drew, width, height, list, sizeof list / sizeof *list); })
static struct PlayWindows known;
static BOOL swapchain;   // what the engine's own table says, the windows' `metal` aside
static unsigned long long look(BOOL drew, int width, int height, const struct PlayWindow *windows, size_t count) {
    static CFAbsoluteTime now = 1000;
    return PlayLookAtWindows(&known, windows, (int)count, swapchain, drew, (CGSize){width, height}, now += 0.25);
}

static void checkWindows(void) {   // which program a window belongs to makes no difference
    enum { Launcher = 1, Game, Box, New };
    const struct PlayWindow launcher = PLAIN(Launcher, 600, 360), large = PLAIN(Launcher, 1000, 600), box = PLAIN(Box, 400, 200),
        direct3D = WINDOW(Game, 808, 634, .metal = 1), openGL = PLAIN(Game, 808, 634), small = PLAIN(Game, 648, 514),   // a frame around the picture
        full = WINDOW(New, 1280, 720), hidden = {.hwnd = Game, .w = 808, .h = 634};
    #define START known = (struct PlayWindows){0}
    #define FOR(looks) for (int i = 0; i < looks; i++)

    check(!look(NO, 1280, 720, NULL, 0) && known.flat, @"no window, no picture: nothing for an on-screen controller to play");
    check(!look(YES, 1280, 720, NULL, 0) && !known.away && !known.flat, @"a picture whose window nobody names is a picture");

    START;   // the engine knows a Direct3D game's window by itself
    FOR(20) check(!LOOK(YES, 1280, 720, WINDOW(New, 1280, 720, .metal = 1)) && !known.away, @"Direct3D: left alone");
    FOR(20) check(!LOOK(YES, 1280, 720, WINDOW(New, 1280, 720, .metal = 1), box) && !known.away && !known.flat, @"Direct3D: a message box stays");

    START;   // OpenGL, or a picture in a child window: only the size tells, the picture's plus a frame
    check(!LOOK(NO, 1280, 720, openGL) && known.flat, @"OpenGL: no picture yet");
    check(LOOK(YES, 800, 600, openGL) == Game && !known.flat, @"OpenGL: found by its size");
    FOR(20) check(LOOK(YES, 800, 600, openGL, box) == Game && !known.away, @"OpenGL: a message box stays");
    check(!LOOK(YES, 800, 600, box), @"an error box as the game's window goes is not the game's");
    FOR(20) check(!LOOK(NO, 800, 600, box) && !known.away && known.flat, @"the error box stays");
    START;
    FOR(12) check(!LOOK(YES, 640, 360, openGL, box), @"a picture of another size: wait for its window");
    check(LOOK(YES, 640, 360, openGL, box) == Game, @"a picture of another size: the largest window's after 3 s");
    START;
    LOOK(YES, 800, 600, openGL);
    FOR(20) check(LOOK(YES, 800, 600, openGL, PLAIN(Box, 1200, 700)) == Game && !known.away, @"a larger tool window that the game opens stays");
    START;
    LOOK(YES, 800, 600, openGL); LOOK(YES, 800, 600, openGL);
    FOR(20) check(!LOOK(YES, 800, 600, hidden, box), @"a box while the game's window is hidden is not the game's");

    START;   // D3DMetal: its frames are not counted, and with its picture in a child window no window of the list has one
    check(!LOOK(NO, 800, 600, openGL) && known.flat, @"D3DMetal: no picture yet");
    swapchain = YES; FOR(20) check(!LOOK(NO, 800, 600, openGL) && !known.flat, @"D3DMetal: a picture in a child window is one");
    swapchain = NO; LOOK(NO, 800, 600, box); check(known.flat, @"D3DMetal: over");

    START;   // full screen by a new window, the old one gone or only hidden
    LOOK(YES, 800, 600, openGL); LOOK(YES, 800, 600, openGL);
    LOOK(YES, 1280, 720, full); check(LOOK(YES, 1280, 720, full) == New, @"a window made anew");
    START;
    LOOK(YES, 800, 600, openGL); LOOK(YES, 800, 600, openGL);
    LOOK(YES, 1280, 720, hidden, full); check(LOOK(YES, 1280, 720, hidden, full) == New, @"a new window, the old one hidden");

    START;   // a launcher starts the game and stays open (the engine lists windows in any order)
    FOR(20) check(!LOOK(NO, 1280, 720, launcher) && !known.away && known.flat, @"a launcher alone stays");
    check(!LOOK(NO, 800, 600, direct3D, launcher) && !known.flat, @"Direct3D: a window made for a picture will have one (D3DMetal's are not counted)");
    FOR(12) check(!LOOK(YES, 800, 600, direct3D, launcher) && !known.away, @"for 3 s it may still close by itself");
    check(!LOOK(YES, 800, 600, direct3D, launcher) && known.away, @"then it goes off the picture");
    LOOK(NO, 800, 600, direct3D, launcher); check(known.away, @"also while the game pauses");
    LOOK(YES, 800, 600, direct3D, launcher, box); check(!known.away, @"a message box is shown");
    LOOK(YES, 800, 600, direct3D, launcher); check(known.away, @"until it is closed");
    LOOK(YES, 800, 600, direct3D, launcher, WINDOW(Box, 1, 1)); check(known.away, @"a window that shows nothing does not count");
    LOOK(YES, 800, 600, direct3D); LOOK(YES, 800, 600, direct3D, launcher); check(!known.away, @"a launcher that comes back is shown");
    START;
    LOOK(NO, 0, 0, large);
    check(!LOOK(YES, 640, 480, large) && !LOOK(YES, 640, 480, small, large), @"a picture before its window: not the launcher's");
    FOR(12) check(LOOK(YES, 640, 480, small, large) == Game, @"OpenGL beside a larger launcher");
    check(known.away, @"the larger launcher goes off the picture");
    LOOK(NO, 640, 480, large); check(!known.away && known.flat, @"and is back when the game is over");

    // The engine shows no plain window as large as the Windows screen. On the screens Local Games' games get by themselves
    // (test_play_options.m) every usual window shows, with its frame; one that fills the screen does on none.
    const int screens[][2] = {{1472, 1024}, {1416, 1064}, {1512, 992}, {1808, 832}, {1640, 920}}, inside[][2] = {{800, 600}, {1024, 768}, {1280, 720}, {1366, 768}};
    #define UNSHOWN(width, height, ...) ({ struct PlayWindows first = {0}; const struct PlayWindow list[] = {__VA_ARGS__}; \
        PlayUnshownWindow(&first, list, sizeof list / sizeof *list, (CGSize){width, height}); })
    for (int s = 0; s < 5; s++) {
        int w = screens[s][0], h = screens[s][1];
        for (int i = 0; i < 4; i++) check(!UNSHOWN(w, h, WINDOW(Game, inside[i][0] + 16, inside[i][1] + 39)), @"a usual window shows");
        check(UNSHOWN(w, h, PLAIN(Launcher, 600, 360), WINDOW(Game, w, h)), @"one over the whole screen doesn't");
        check(!UNSHOWN(w, h, WINDOW(Game, w, h, .metal = 1)) && !UNSHOWN(w, h, PLAIN(Game, w, h)) && !UNSHOWN(w, h, {.hwnd = Game, .w = w, .h = h}),
              @"with a 3D picture, or painted all the same, or hidden: nothing to say");
    }
    check(UNSHOWN(1152, 800, WINDOW(Game, 1040, 807)), @"nor does one that is nearly as large: the engine rounds up to 128");
    // Of a window larger than the screen the engine takes the part that is on it.
    check(!UNSHOWN(800, 600, WINDOW(Game, 816, 639, .x = 100, .y = 100)), @"one that hangs over an edge shows");
    check(UNSHOWN(800, 600, WINDOW(Game, 816, 639)) && UNSHOWN(800, 600, WINDOW(Game, 816, 639, .x = -8, .y = -31)), @"but not one that covers the screen");
    check(!UNSHOWN(800, 600, WINDOW(Game, 1000, 700, .x = -400)) && !UNSHOWN(800, 600, WINDOW(Game, 900, 700, .x = 900)), @"nor is one over that covers half of it, or is off it");
    struct PlayWindows look = {0};   // a game that goes from a window to the whole screen: what it had painted still counts
    const struct PlayWindow window[] = {WINDOW(Game, 816, 639, .painted = 90)}, whole[] = {WINDOW(Game, 1472, 1024, .painted = 90)}, paints[] = {WINDOW(Game, 1472, 1024, .painted = 91)};
    #define NEXT(list) PlayUnshownWindow(&look, list, 1, (CGSize){1472, 1024})
    check(!NEXT(window) && !NEXT(window), @"in its window it shows");
    NEXT(whole);
    check(NEXT(whole) && NEXT(whole), @"over the whole screen it doesn't, though it painted before");
    check(!NEXT(paints) && NEXT(paints), @"until it paints again");
}

int main(void) {
    @autoreleasepool {
        checkWindows();
        NSFileManager *fm = NSFileManager.defaultManager;
        NSString *root = [NSTemporaryDirectory() stringByAppendingPathComponent:[@"play-setup-" stringByAppendingString:NSUUID.UUID.UUIDString]];
        NSString *home = [root stringByAppendingPathComponent:@"Home"], *install = [home stringByAppendingPathComponent:@"Games/Heroic/Fake Game"];
        NSString *compat = [home stringByAppendingPathComponent:@"Games/Heroic/Prefixes/1207658924"], *prefix = [compat stringByAppendingPathComponent:@"pfx"];
        NSString *support = [home stringByAppendingPathComponent:@"Library/Application Support/heroic/gogdlConfig/heroic_gogdl/gog-support/1207658924/1207658924"];
        for (NSString *dir in @[install, [prefix stringByAppendingPathComponent:@"drive_c"], support])
            check([fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil], @"folders");
        NSString *setupExe = [support stringByAppendingPathComponent:@"setup_fake.exe"];
        check([fm createFileAtPath:setupExe contents:[NSData data] attributes:nil], @"the installer");
        NSString *zInstall = [@"Z:" stringByAppendingString:[install stringByReplacingOccurrencesOfString:@"/" withString:@"\\"]];
        NSDictionary *wineEnv = @{@"WINEPREFIX": prefix, @"PROTON_VERB": @"run", @"WINEDLLOVERRIDES": @"winemenubuilder.exe=d"};
        NSString *setup = [compat stringByAppendingPathComponent:@"macshack-setup.json"];
        writeJSON(@[
            @{@"argv": @[@"reg", @"add", @"HKLM\\SOFTWARE\\WOW6432Node\\GOG.com\\GalaxyClient\\paths", @"/v", @"client", @"/t", @"REG_SZ",
                         @"/d", @"C:\\Program Files\\GOG \"Galaxy\"", @"/f"], @"env": wineEnv, @"cwd": NSNull.null},
            @{@"argv": @[@"/old/redist.exe"], @"env": wineEnv, @"done": @YES},
            @{@"argv": @[setupExe, @"/VERYSILENT", [@"/DIR=" stringByAppendingString:zInstall], @"/LANG=english"], @"env": wineEnv, @"cwd": install},
            @{@"argv": @[@"/old/failed.exe"], @"env": wineEnv, @"done": @NO},
            @{@"argv": @[@"reg", @"add", @"HKEY_CLASSES_ROOT\\com.epicgames.launcher", @"/f"], @"env": wineEnv, @"cwd": NSNull.null},
            @{@"argv": @[@"reg", @"add", @"HKCU\\Software\\Fake", @"/v", @"Size", @"/t", @"REG_DWORD", @"/d", @"0x1f", @"/f", @"/reg:64"], @"env": wineEnv},
            @{@"argv": @[@"/elsewhere/tool.exe"], @"env": wineEnv, @"cwd": NSNull.null},
        ], setup);
        NSString *gameLink = @"C:\\Program Files (x86)\\Steam\\steamapps\\common\\Fake Game";
        NSArray *links = @[@[[prefix stringByAppendingPathComponent:@"drive_c"], @"C:"], @[install, gameLink], @[home, @"C:\\macshack\\home"]];

        NSArray<NSDictionary *> *requests = PlaySetupRequests(setup, prefix, links);
        check(requests.count == 5, [NSString stringWithFormat:@"five steps not yet tried, not %lu", (unsigned long)requests.count]);
        for (NSDictionary *r in requests) check([r[@"prefix"] isEqual:prefix], @"each request has the game's prefix");
        check([[requests valueForKey:@"entry"] isEqual:(@[@0, @2, @4, @5, @6])], @"in the file's order, the tried ones skipped");
        NSDictionary *reg = requests[0];
        check([reg[@"run"] isEqual:@"regedit"], @"a reg add runs regedit");
        check([reg[@"reg"] hasPrefix:@"Windows Registry Editor Version 5.00\r\n\r\n[HKEY_LOCAL_MACHINE\\SOFTWARE\\WOW6432Node\\GOG.com\\GalaxyClient\\paths]\r\n"] &&
              [reg[@"reg"] containsString:@"\"client\"=\"C:\\\\Program Files\\\\GOG \\\"Galaxy\\\"\"\r\n"], [@"the .reg text: " stringByAppendingString:reg[@"reg"] ?: @"none"]);
        NSDictionary *installer = requests[1];
        NSString *runAs = @"C:\\macshack\\home\\Library\\Application Support\\heroic\\gogdlConfig\\heroic_gogdl\\gog-support\\1207658924\\1207658924\\setup_fake.exe";
        check([installer[@"run"] isEqual:runAs], [@"the installer by its Windows path: " stringByAppendingString:installer[@"run"] ?: @"none"]);
        NSString *args = [NSString stringWithFormat:@"/VERYSILENT \"/DIR=%@\" /LANG=english", gameLink];
        check([installer[@"args"] isEqual:args], [@"its arguments, the install folder mapped: " stringByAppendingString:installer[@"args"] ?: @"none"]);
        check([installer[@"dir"] isEqual:gameLink] && !installer[@"env"] && !installer[@"error"], @"its folder, no Wine environment");
        check([requests[2][@"reg"] isEqual:@"Windows Registry Editor Version 5.00\r\n\r\n[HKEY_CLASSES_ROOT\\com.epicgames.launcher]\r\n\r\n"], @"a key-only reg add");
        check([requests[3][@"reg"] containsString:@"[HKEY_CURRENT_USER\\Software\\Fake]\r\n\"Size\"=dword:0000001f\r\n"], @"a REG_DWORD");
        check(requests[4][@"error"] && !requests[4][@"run"], @"a path that maps nowhere fails its step");

        NSMutableDictionary<NSString *, NSData *> *files = [NSMutableDictionary dictionary];
        NSString *script = PlaySetupScript(requests, @"C:\\macshack", gameLink, [NSString stringWithFormat:@"\"%@\\Game.exe\" -windowed", gameLink],
                                           ^(NSString *name, NSData *bytes) { files[name] = bytes; });
        NSArray *lines = [script componentsSeparatedByString:@"\r\n"];
        NSString *log = @" >>\"C:\\macshack\\setup-log.txt\" 2>&1";
        NSUInteger regAt = [lines indexOfObject:[@"regedit /s \"C:\\macshack\\setup-0.reg\"" stringByAppendingString:log]];
        NSUInteger installerAt = [lines indexOfObject:[NSString stringWithFormat:@"\"%@\" %@%@", runAs, args, log]];
        NSUInteger startedAt = [lines indexOfObject:@"(echo started)>\"C:\\macshack\\started.txt\""];
        NSUInteger gameAt = [lines indexOfObject:[NSString stringWithFormat:@"\"%@\\Game.exe\" -windowed", gameLink]];
        check(regAt != NSNotFound && installerAt != NSNotFound && startedAt != NSNotFound && gameAt != NSNotFound &&
              regAt < installerAt && installerAt < startedAt && startedAt < gameAt, [@"the script runs the steps in order, then the game:\n" stringByAppendingString:script]);
        check([lines[1] isEqual:@"(echo cmd runs the setup script)>>\"C:\\macshack\\setup-log.txt\""], @"the script logs that cmd runs it");
        check([lines[regAt - 1] isEqual:@"(echo begun)>\"C:\\macshack\\begun-0.txt\""], @"each step marks that it began");
        check([lines[regAt + 1] isEqual:@"set MACSHACK_STATUS=%ERRORLEVEL%"] &&
              [lines[regAt + 2] isEqual:@"(echo %MACSHACK_STATUS%)>\"C:\\macshack\\status-0.txt\""] &&
              [lines[regAt + 3] isEqual:@"(echo step 0 exit %MACSHACK_STATUS%)>>\"C:\\macshack\\setup-log.txt\""], @"each step's status into its file and the log");
        check([lines[installerAt - 1] isEqual:[NSString stringWithFormat:@"cd /d \"%@\"%@", gameLink, log]], @"a step from its folder");
        check([lines[gameAt - 1] isEqual:[NSString stringWithFormat:@"cd /d \"%@\"%@", gameLink, log]], @"the game from its folder");
        check([lines[gameAt + 1] isEqual:@"(echo the game exited %ERRORLEVEL%)>>\"C:\\macshack\\setup-log.txt\""], @"the game's end in the log");
        NSString *header = [[NSString alloc] initWithData:files[@"setup-log.txt"] encoding:NSUTF8StringEncoding];
        check([header hasPrefix:@"step 0: regedit /s \"C:\\macshack\\setup-0.reg\"\r\n"] &&
              [header containsString:[NSString stringWithFormat:@"step 2: (in %@) \"%@\" %@\r\n", gameLink, runAs, args]],
              [@"the log starts with each step's command line: " stringByAppendingString:header ?: @"none"]);
        check(![script containsString:@"tool.exe"], @"a failed step is not in the script");
        const uint8_t *bom = files[@"setup-0.reg"].bytes;
        check(files[@"setup-0.reg"].length > 2 && bom[0] == 0xff && bom[1] == 0xfe, @"the .reg file is UTF-16LE with its mark");
        check([[[NSString alloc] initWithData:files[@"setup-0.reg"] encoding:NSUTF16StringEncoding] isEqual:reg[@"reg"]], @"the .reg file is the text");

        // The steps' results: the registry worked, the installer failed, the key-only reg add was not reached.
        NSDictionary<NSNumber *, NSNumber *> *statuses = @{@0: @0, @2: @1, @5: @0};
        NSString *notes = PlaySetupRecord(setup, requests, ^NSNumber *(NSDictionary *r) { return statuses[r[@"entry"]]; }, nil);
        NSArray *left = readJSON(setup);
        check(left.count == 4, [NSString stringWithFormat:@"four steps left, not %lu", (unsigned long)left.count]);
        check([left[0][@"argv"][0] isEqual:setupExe] && [left[0][@"done"] isEqual:@NO], @"the failed installer stays, done false");
        check([left[1][@"argv"][0] isEqual:@"/old/failed.exe"] && [left[1][@"done"] isEqual:@NO], @"an earlier failure stays");
        check([left[2][@"argv"][2] isEqual:@"HKEY_CLASSES_ROOT\\com.epicgames.launcher"] && [left[2][@"done"] isEqual:@NO], @"a step not reached failed, done false");
        check([left[3][@"argv"][0] isEqual:@"/elsewhere/tool.exe"] && [left[3][@"done"] isEqual:@NO], @"a step that did not map failed");
        check([notes containsString:@"exit 1"] && [notes containsString:@"not reached"], [@"the notes: " stringByAppendingString:notes]);
        check(PlaySetupRequests(setup, prefix, links).count == 0, @"next time nothing is tried: the game starts");
        // A setup whose steps all work leaves [].
        writeJSON(@[@{@"argv": @[setupExe], @"cwd": install}, @{@"argv": @[@"reg", @"add", @"HKCU\\Software\\Fake", @"/f"]}], setup);
        requests = PlaySetupRequests(setup, prefix, links);
        PlaySetupRecord(setup, requests, ^NSNumber *(NSDictionary *r) { (void)r; return @0; }, nil);
        check(requests.count == 2 && [readJSON(setup) isEqual:@[]], @"all worked: []");
        // A step that began and never ended took the session down with it (the engine runs every Windows program of a
        // launch in one process): it failed, so the next launch reaches the game; the step after it was not reached.
        writeJSON(@[@{@"argv": @[setupExe], @"cwd": install}, @{@"argv": @[@"reg", @"add", @"HKCU\\Software\\Fake", @"/f"]}], setup);
        requests = PlaySetupRequests(setup, prefix, links);
        notes = PlaySetupRecord(setup, requests, ^NSNumber *(NSDictionary *r) { (void)r; return nil; },
                                ^BOOL(NSDictionary *r) { return [r[@"entry"] isEqual:@0]; });
        left = readJSON(setup);
        check(left.count == 2 && [left[0][@"done"] isEqual:@NO] && [left[1][@"done"] isEqual:@NO],
              [NSString stringWithFormat:@"a step that ended the session failed, and the one after it: %@", left]);
        check([notes containsString:@"began, and the session ended"] && [notes containsString:@"not reached"], [@"the notes: " stringByAppendingString:notes]);
        check(PlaySetupRequests(setup, prefix, links).count == 0, @"next time nothing is tried: the game starts");
        // cmd never ran the script (nothing began, no status): every step failed, none is tried again.
        writeJSON(@[@{@"argv": @[setupExe], @"cwd": install}], setup);
        requests = PlaySetupRequests(setup, prefix, links);
        notes = PlaySetupRecord(setup, requests, ^NSNumber *(NSDictionary *r) { (void)r; return nil; }, ^BOOL(NSDictionary *r) { (void)r; return NO; });
        check([readJSON(setup)[0][@"done"] isEqual:@NO] && PlaySetupRequests(setup, prefix, links).count == 0,
              [@"a script that never ran leaves no step to try again: " stringByAppendingString:notes]);
        // A queue written before the kit skipped GOG's redistributables (Death's Door's ISI step): skipped, not in the
        // script, and gone from the file with a note; the step after it runs.
        NSString *isi = [home stringByAppendingPathComponent:@"Library/Application Support/heroic/tools/redist/gog/__redist/ISI/scriptinterpreter.exe"];
        writeJSON(@[@{@"argv": @[isi, @"/VERYSILENT", [@"/DIR=" stringByAppendingString:zInstall]], @"cwd": install},
                    @{@"argv": @[setupExe], @"cwd": install}], setup);
        requests = PlaySetupRequests(setup, prefix, links);
        check(requests.count == 2 && requests[0][@"skip"] && !requests[0][@"run"] && !requests[1][@"skip"], @"the redistributable is skipped");
        script = PlaySetupScript(requests, @"C:\\macshack", gameLink, @"game.exe", ^(NSString *name, NSData *bytes) { (void)name; (void)bytes; });
        check(![script containsString:@"scriptinterpreter"] && [script containsString:@"setup_fake.exe"], @"the redistributable is not in the script");
        notes = PlaySetupRecord(setup, requests, ^NSNumber *(NSDictionary *r) { (void)r; return @0; }, nil);
        check([readJSON(setup) isEqual:@[]] && [notes containsString:@"skipped: one of GOG's redistributables"], [@"skipped and gone: " stringByAppendingString:notes]);
        writeJSON(@[], setup);
        check(PlaySetupRequests(setup, prefix, links).count == 0, @"nothing left to run");
        check(PlaySetupRequests([root stringByAppendingPathComponent:@"none.json"], prefix, links).count == 0, @"no file: no steps");
        // The first-frame deadline: 120 s from the start without setup steps, as before; with them, 120 s from the
        // moment the script reaches the game (started.txt), however long the steps took.
        CFAbsoluteTime clock = 1000;
        check(!PlayFirstFrameOverdue(1119, &clock, nil) && PlayFirstFrameOverdue(1121, &clock, nil) && clock == 1000,
              @"without setup steps: 120 s from the start");
        NSString *started = [prefix stringByAppendingPathComponent:@"drive_c/macshack/started.txt"];
        check([fm createDirectoryAtPath:started.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil], @"drive_c/macshack");
        clock = 1000;
        check(!PlayFirstFrameOverdue(1300, &clock, started) && !PlayFirstFrameOverdue(1900, &clock, started) && clock == 1900,
              @"while the setup steps run, no deadline");
        check([fm createFileAtPath:started contents:[@"started\r\n" dataUsingEncoding:NSUTF8StringEncoding] attributes:nil], @"started.txt");
        check(!PlayFirstFrameOverdue(2000, &clock, started) && PlayFirstFrameOverdue(2021, &clock, started) && clock == 1900,
              @"once the game starts: 120 s from the steps' end");
        // The Amazon variables (macshack-amazon.json): only the five keys, the two folders as Windows paths through the
        // home link, a folder that maps nowhere left out and counted, anything unreadable an empty result.
        NSString *amazon = [root stringByAppendingPathComponent:@"macshack-amazon.json"];
        NSArray *homeLinks = @[@[home, @"C:\\macshack\\home"]];
        NSString *fuel = [home stringByAppendingPathComponent:@"Library/Application Support/heroic/nile_config/nile/SDK/Amazon Games Services/Legacy"];
        NSDictionary *five = @{@"FUEL_DIR": fuel, @"AMAZON_GAMES_SDK_PATH": [home stringByAppendingPathComponent:@"Library/sdk"],
                               @"AMAZON_GAMES_FUEL_PRODUCT_SKU": @"amzn1.made.up", @"AMAZON_GAMES_FUEL_DISPLAY_NAME": @"A B \"C\" \u00e9",
                               @"AMAZON_GAMES_FUEL_ENTITLEMENT_ID": @"ent-1"};   // the names must equal host/ShackHeroic.m's list
        NSMutableDictionary *withOther = [five mutableCopy];
        withOther[@"OTHER"] = @"x";
        writeJSON(withOther, amazon);
        NSUInteger leftOut = 99;
        NSDictionary *env = PlayAmazonEnvironment(amazon, homeLinks, &leftOut);
        check(env.count == 5 && !env[@"OTHER"] && leftOut == 0, @"the five keys only");
        check([env[@"FUEL_DIR"] isEqualToString:@"C:\\macshack\\home\\Library\\Application Support\\heroic\\nile_config\\nile\\SDK\\Amazon Games Services\\Legacy"],
              [@"FUEL_DIR as a Windows path: " stringByAppendingString:env[@"FUEL_DIR"] ?: @"nil"]);
        check([env[@"AMAZON_GAMES_SDK_PATH"] isEqualToString:@"C:\\macshack\\home\\Library\\sdk"], @"SDK path mapped");
        check([env[@"AMAZON_GAMES_FUEL_DISPLAY_NAME"] isEqualToString:five[@"AMAZON_GAMES_FUEL_DISPLAY_NAME"]], @"the display name unchanged");
        NSMutableDictionary *outside = [five mutableCopy];
        outside[@"FUEL_DIR"] = @"/elsewhere/Legacy";
        writeJSON(outside, amazon);
        env = PlayAmazonEnvironment(amazon, homeLinks, &leftOut);
        check(env.count == 4 && !env[@"FUEL_DIR"] && leftOut == 1, @"a folder that maps nowhere is left out and counted");
        NSMutableDictionary *number = [five mutableCopy];
        number[@"AMAZON_GAMES_FUEL_ENTITLEMENT_ID"] = @5;
        writeJSON(number, amazon);
        env = PlayAmazonEnvironment(amazon, homeLinks, &leftOut);
        check(env.count == 4 && !env[@"AMAZON_GAMES_FUEL_ENTITLEMENT_ID"] && leftOut == 0, @"a non-string value is left out");
        check([@"{not json" writeToFile:amazon atomically:YES encoding:NSUTF8StringEncoding error:nil]
              && PlayAmazonEnvironment(amazon, homeLinks, &leftOut).count == 0, @"garbled file");
        writeJSON(@[@"FUEL_DIR"], amazon);
        check(PlayAmazonEnvironment(amazon, homeLinks, &leftOut).count == 0, @"an array");
        check(PlayAmazonEnvironment([root stringByAppendingPathComponent:@"none-amazon.json"], homeLinks, NULL).count == 0, @"no file");
        // /private/var and /var are one folder: Foundation only strips /private from a path that exists, so a folder that
        // is not there yet (FUEL_DIR before the game's first run) must still map under a link given in the other form.
        NSString *real = [NSTemporaryDirectory() stringByAppendingPathComponent:[@"play-form-" stringByAppendingString:NSUUID.UUID.UUIDString]];
        check([fm createDirectoryAtPath:real withIntermediateDirectories:YES attributes:nil error:nil], @"form folder");
        NSString *resolved = real.stringByResolvingSymlinksInPath;   // /var/... resolves to /private/var/...
        NSString *shortForm = [resolved hasPrefix:@"/private/var/"] ? [resolved substringFromIndex:8] : resolved;
        NSString *longForm = [resolved hasPrefix:@"/var/"] ? [@"/private" stringByAppendingString:resolved] : resolved;
        check(![shortForm isEqualToString:longForm], @"the temp folder has both /var and /private/var forms");
        NSString *ghost = @"/Library/Not Yet/Legacy";
        writeJSON(@{@"FUEL_DIR": [longForm stringByAppendingString:ghost]}, amazon);
        env = PlayAmazonEnvironment(amazon, @[@[shortForm, @"C:\\h"]], &leftOut);
        check([env[@"FUEL_DIR"] isEqualToString:@"C:\\h\\Library\\Not Yet\\Legacy"] && leftOut == 0, @"/private path, link without it");
        writeJSON(@{@"FUEL_DIR": [shortForm stringByAppendingString:ghost]}, amazon);
        env = PlayAmazonEnvironment(amazon, @[@[longForm, @"C:\\h"]], &leftOut);
        check([env[@"FUEL_DIR"] isEqualToString:@"C:\\h\\Library\\Not Yet\\Legacy"] && leftOut == 0, @"path without /private, link with it");

        // The registry: values reach the game through HKCU\Environment in <prefix>/user.reg.
        NSString *regPrefix = [root stringByAppendingPathComponent:@"regpfx"], *userReg = [regPrefix stringByAppendingPathComponent:@"user.reg"];
        check([fm createDirectoryAtPath:regPrefix withIntermediateDirectories:YES attributes:nil error:nil], @"reg prefix");
        NSArray<NSString *> *keys = PlayAmazonKeys();
        check(keys.count == 5 && [keys containsObject:@"FUEL_DIR"] && [keys containsObject:@"AMAZON_GAMES_FUEL_DISPLAY_NAME"], @"five keys");
        check(PlayRegistryEnvironment(regPrefix, keys, nil) == nil && ![fm fileExistsAtPath:userReg], @"missing + nil does nothing");
        NSMutableDictionary *vals = [NSMutableDictionary dictionary];
        for (NSString *k in keys) vals[k] = [@"v1-" stringByAppendingString:k];
        vals[@"AMAZON_GAMES_FUEL_DISPLAY_NAME"] = @"A \"B\" \\ \u00e9";
        check(PlayRegistryEnvironment(regPrefix, keys, vals) == nil, @"missing + values writes");
        NSString *made = [NSString stringWithContentsOfFile:userReg encoding:NSUTF8StringEncoding error:nil];
        check([made hasPrefix:@"WINE REGISTRY Version 2\n;; All keys relative to \\\\User\\\\S-1-5-21-0-0-0-1000\n\n#arch=win64\n"], @"header");
        check([made containsString:@"\n[Environment]\n"] && [made containsString:@"\n\"AMAZON_GAMES_FUEL_DISPLAY_NAME\"=\"A \\\"B\\\" \\\\ \\x00e9\"\n"], @"escaped display name");
        NSString *base = @"WINE REGISTRY Version 2\n\n#arch=win64\n\n[Environment] 1765000000\n#time=1dc0\n\"TEMP\"=str(2):\"C:\\\\tmp\"\n"
                          "\"FUEL_DIR\"=\"stale\"\n\"TMP\"=\"C:\\\\tmp\"\n\n[Software\\\\Other] 1765000001\n\"FUEL_DIR\"=\"other\"\n";
        check([base writeToFile:userReg atomically:YES encoding:NSUTF8StringEncoding error:nil], @"write user.reg");
        check([fm setAttributes:@{NSFilePosixPermissions: @0640} ofItemAtPath:userReg error:nil], @"mode");
        check(PlayRegistryEnvironment(regPrefix, keys, vals) == nil, @"set");
        NSString *got = [NSString stringWithContentsOfFile:userReg encoding:NSUTF8StringEncoding error:nil];
        check([got containsString:@"\"TEMP\"=str(2):\"C:\\\\tmp\"\n\"TMP\"="] && [got containsString:@"[Software\\\\Other] 1765000001\n\"FUEL_DIR\"=\"other\"\n"], @"others kept");
        check(![got containsString:@"\"stale\""], @"stale removed");
        for (NSString *k in keys) check([got containsString:[NSString stringWithFormat:@"\"%@\"=", k]], @"five present");
        check([[fm attributesOfItemAtPath:userReg error:nil][NSFilePosixPermissions] isEqual:@0640], @"mode kept");
        for (NSString *k in keys) vals[k] = [@"v2-" stringByAppendingString:k];
        check(PlayRegistryEnvironment(regPrefix, keys, vals) == nil, @"set again");
        got = [NSString stringWithContentsOfFile:userReg encoding:NSUTF8StringEncoding error:nil];
        for (NSString *k in keys) {
            NSString *needle = [NSString stringWithFormat:@"\"%@\"=", k];
            check([got containsString:[needle stringByAppendingFormat:@"\"v2-%@\"", k]], @"new value");
            check(![got containsString:[@"\"v1-" stringByAppendingString:k]], @"old value gone");
        }
        check([got componentsSeparatedByString:@"AMAZON_GAMES_SDK_PATH\"="].count == 2, @"one line per name");
        check([got componentsSeparatedByString:@"\"FUEL_DIR\"="].count == 3, @"FUEL_DIR: ours plus the other key's");
        check(PlayRegistryEnvironment(regPrefix, keys, nil) == nil, @"clear");
        got = [NSString stringWithContentsOfFile:userReg encoding:NSUTF8StringEncoding error:nil];
        check(![got containsString:@"AMAZON_GAMES"] && [got containsString:@"\"TEMP\"="] && [got containsString:@"\"TMP\"="]
              && [got containsString:@"\"FUEL_DIR\"=\"other\""] && ![got containsString:@"\"stale\""] && [got containsString:@"#time=1dc0"], @"clear keeps the rest");
        // Nothing to remove and nothing to set: the file is not written (every Steam game start clears).
        struct stat before, after;
        check(stat(userReg.fileSystemRepresentation, &before) == 0, @"stat before");
        usleep(20000);
        check(PlayRegistryEnvironment(regPrefix, keys, nil) == nil, @"clear again");
        check(stat(userReg.fileSystemRepresentation, &after) == 0 && before.st_ino == after.st_ino
              && before.st_mtimespec.tv_sec == after.st_mtimespec.tv_sec && before.st_mtimespec.tv_nsec == after.st_mtimespec.tv_nsec,
              @"nothing to clear leaves the file alone");
        // A removed value that Wine wrapped over lines takes its continuation lines with it.
        NSString *wrapped = @"WINE REGISTRY Version 2\n\n[Environment] 1\n\"FUEL_DIR\"=hex(1):41,00,42,00,\\\n  43,00,44,00,\\\n  00,00\n\"KEEP\"=\"1\"\n\n[Other] 2\n\"x\"=\"y\"\n";
        check([wrapped writeToFile:userReg atomically:YES encoding:NSUTF8StringEncoding error:nil], @"write wrapped");
        check(PlayRegistryEnvironment(regPrefix, keys, nil) == nil, @"clear wrapped");
        got = [NSString stringWithContentsOfFile:userReg encoding:NSUTF8StringEncoding error:nil];
        check([got isEqualToString:@"WINE REGISTRY Version 2\n\n[Environment] 1\n\"KEEP\"=\"1\"\n\n[Other] 2\n\"x\"=\"y\"\n"], @"continuation lines dropped");
        // Wine's value names are case-insensitive: a lower-case one of ours is cleared too.
        NSString *lower = @"WINE REGISTRY Version 2\n\n[Environment] 1\n\"fuel_dir\"=\"x\"\n\"KEEP\"=\"1\"\n";
        check([lower writeToFile:userReg atomically:YES encoding:NSUTF8StringEncoding error:nil], @"write lower");
        check(PlayRegistryEnvironment(regPrefix, keys, nil) == nil, @"clear lower");
        got = [NSString stringWithContentsOfFile:userReg encoding:NSUTF8StringEncoding error:nil];
        check([got isEqualToString:@"WINE REGISTRY Version 2\n\n[Environment] 1\n\"KEEP\"=\"1\"\n"], @"lower-case name cleared");

        // FUEL_DIR's parent, when it is inside the shared home.
        NSString *homeDir = [real stringByAppendingPathComponent:@"Home"];
        writeJSON(@{@"FUEL_DIR": [homeDir stringByAppendingString:@"/x/SDK/Amazon Games Services/Legacy"]}, amazon);
        check([PlayAmazonFuelParent(amazon, homeDir) isEqualToString:[homeDir stringByAppendingString:@"/x/SDK/Amazon Games Services"]], @"fuel parent");
        writeJSON(@{@"FUEL_DIR": @"/elsewhere/SDK/Legacy"}, amazon);
        check(PlayAmazonFuelParent(amazon, homeDir) == nil, @"outside home: no parent");
        writeJSON(@{@"FUEL_DIR": [homeDir stringByAppendingString:@"/../out/Legacy"]}, amazon);
        check(PlayAmazonFuelParent(amazon, homeDir) == nil, @"dot-dot out of home: no parent");
        writeJSON(@{@"X": @"y"}, amazon);
        check(PlayAmazonFuelParent(amazon, homeDir) == nil, @"no FUEL_DIR: no parent");

        // Links left by an earlier engine: only the dead ones into Windows/engine go.
        NSString *sys = [real stringByAppendingPathComponent:@"pfx/drive_c/windows/system32"], *engineDir = [real stringByAppendingPathComponent:@"Windows/engine/arm64ec-windows"];
        for (NSString *d in @[sys, engineDir]) [fm createDirectoryAtPath:d withIntermediateDirectories:YES attributes:nil error:nil];
        [@"new" writeToFile:[engineDir stringByAppendingPathComponent:@"live.dll"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
        [@"own" writeToFile:[sys stringByAppendingPathComponent:@"real.dll"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
        void (^linkTo)(NSString *, NSString *) = ^(NSString *name, NSString *target) {
            [fm createSymbolicLinkAtPath:[sys stringByAppendingPathComponent:name] withDestinationPath:target error:nil];
        };
        linkTo(@"live.dll", [engineDir stringByAppendingPathComponent:@"live.dll"]);
        linkTo(@"dead.dll", [engineDir stringByAppendingPathComponent:@"gone.dll"]);
        linkTo(@"other.dll", @"/elsewhere/gone.dll");
        check(PlayRemoveDeadEngineLinks([real stringByAppendingPathComponent:@"pfx"]) == 1, @"one dead engine link");
        NSArray *leftLinks = [[fm contentsOfDirectoryAtPath:sys error:nil] sortedArrayUsingSelector:@selector(compare:)];
        check([leftLinks isEqualToArray:@[@"live.dll", @"other.dll", @"real.dll"]], @"live, foreign and real files stay");

        // A point of the picture as a Windows-screen pixel, on a screen of 1280x720.
        CGSize screen = {1280, 720};
        CGRect all = {{0, 0}, screen}, window = {{240, 70}, {800, 600}}, tooLarge = {{-100, -50}, {1920, 1080}};
        BOOL (^lands)(double, double, CGRect, int, int) = ^BOOL(double x, double y, CGRect shown, int px, int py) {
            CGPoint p = PlayScreenPoint(x, y, shown, screen);
            return p.x == px && p.y == py;
        };
        check(lands(0, 0, all, 0, 0) && lands(1, 1, all, 1279, 719) && lands(0.5, 0.2501, all, 640, 180), @"a full-screen game: the whole screen");
        check(lands(0, 0, window, 240, 70) && lands(1, 1, window, 1039, 669) && lands(0.5, 0.5, window, 640, 370), @"a game in a window: its client area");
        check(lands(-0.2, -0.2, window, 240, 70) && lands(1.2, 1.2, window, 1039, 669), @"the mouse beside the picture: its edge");
        check(lands(0, 0, tooLarge, 0, 0) && lands(1, 1, tooLarge, 1279, 719), @"a window larger than the screen: never off the screen");
        [fm removeItemAtPath:real error:nil];
        [fm removeItemAtPath:root error:nil];
        printf("play setup ok\n");
    }
    return 0;
}
