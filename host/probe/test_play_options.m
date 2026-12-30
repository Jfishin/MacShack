// Mac check: a Windows game's default screen and its launch-option settings (play/PlayOptions.m).
//   clang -fobjc-arc -Iplay -Ihost play/PlayOptions.m host/probe/test_play_options.m -framework Foundation -framework CoreGraphics -o /tmp/t && /tmp/t
// Expect `play options ok`.
#import "PlayOptions.h"
#import <sys/mman.h>

static NSMutableDictionary<NSString *, NSString *> *gEnv;
static void set(const char *name, const char *value) { gEnv[@(name)] = @(value); }
static int gFailed;
#define CHECK(c) do { if (!(c)) { printf("FAILED line %d: %s\n", __LINE__, #c); gFailed = 1; } } while (0)

static NSMutableDictionary *apply(NSString *tokens, NSString *config) {
    gEnv = [NSMutableDictionary dictionary];
    NSMutableDictionary *request = [NSMutableDictionary dictionary];
    ShackPlayApplyOptions(tokens, request, config, set);
    return request;
}

// A game's folder with `files` (a path and what is in it) in the data folder "Garden", and the engine's log beside it.
static NSData *bit8(NSString *words) { return [words dataUsingEncoding:NSUTF8StringEncoding]; }
static NSData *bit16(NSString *words) { return [words dataUsingEncoding:NSUTF16LittleEndianStringEncoding]; }
// The fixed part of an Unreal program's version resource: its mark, its own version, the engine's.
static NSData *made(uint16_t major, uint16_t minor) { return [NSData dataWithBytes:(uint16_t[]){0x04bd, 0xfeef, 0, 1, minor, major, 0, 4} length:16]; }
static NSString *gFolder, *gSaid;
static void game(NSDictionary<NSString *, NSData *> *files, NSString *log) {
    if (gFolder) [NSFileManager.defaultManager removeItemAtPath:gFolder error:nil];
    gFolder = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    [NSFileManager.defaultManager createDirectoryAtPath:[gFolder stringByAppendingPathComponent:@"Garden/Game"] withIntermediateDirectories:YES attributes:nil error:nil];
    for (NSString *file in files) {
        NSMutableData *program = [NSMutableData dataWithLength:4097];   // an odd offset, too
        [program appendData:files[file]];
        NSString *at = [[gFolder stringByAppendingPathComponent:@"Garden/Game"] stringByAppendingPathComponent:file];
        [NSFileManager.defaultManager createDirectoryAtPath:at.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
        [program writeToFile:at atomically:NO];
    }
    [bit8(log) writeToFile:[gFolder stringByAppendingPathComponent:@"madeira-log.txt"] atomically:NO];
}
// What MacShack adds for the program at `path` of that game, and what it says about it.
static NSString *tokensBy(NSString *log, NSString *path, NSString *options) {
    NSString *data = [gFolder stringByAppendingPathComponent:@"Garden"];
    gSaid = @"";
    return ShackPlayOptionsFor([[data stringByAppendingPathComponent:@"Game"] stringByAppendingPathComponent:path], options, data, log,
                               ^(NSString *line) { gSaid = [gSaid stringByAppendingFormat:@"%@\n", line]; });
}
static NSString *tokens(NSString *path, NSString *options) { return tokensBy([gFolder stringByAppendingPathComponent:@"madeira-log.txt"], path, options); }
static NSString *added(NSDictionary<NSString *, NSData *> *files, NSString *path, NSString *options) {
    game(files, @"");
    return tokens(path, options);
}

// The engine's one reservation for a web browser is refused, as if iOS had no room there. Everything else is iOS's to answer.
static void engineMap(void) {
    void *(*map)(void *, size_t, int, int, int, off_t) = ShackPlayEngineMap;
    void *const browser = (void *)0x7200000000;
    const size_t size = 0x1ffff0000, page = 0x4000;
    const int reserve = MAP_PRIVATE | MAP_ANON;
    errno = 0;
    CHECK(map(browser, size, PROT_NONE, reserve | MAP_FIXED, -1, 0) == MAP_FAILED && errno == ENOMEM);
    char *other = map(NULL, size, PROT_NONE, reserve, -1, 0);   // elsewhere
    CHECK(other != MAP_FAILED && map(other, size, PROT_NONE, reserve | MAP_FIXED, -1, 0) == other && !munmap(other, size));
    for (int access = 0; access < 2; access++) {                // there, by the game
        char *there = map(browser, page, access ? PROT_READ | PROT_WRITE : PROT_NONE, reserve | MAP_FIXED, -1, 0);
        CHECK(there == browser);
        if (access && there == browser) there[page - 1] = 1;
        munmap(there, page);
    }
    CHECK(map(NULL, 0, PROT_NONE, reserve, -1, 0) == MAP_FAILED && errno == EINVAL);
    FILE *file = tmpfile();                                     // and a file's bytes, from an offset
    for (int i = 0; i < 2 * (int)page; i++) fputc(i < (int)page ? 'a' : 'b', file);
    fflush(file);
    char *bytes = map(NULL, page, PROT_READ, MAP_PRIVATE, fileno(file), page);
    CHECK(bytes != MAP_FAILED && bytes[0] == 'b');
    fclose(file);
}

int main(void) {
    engineMap();
    #define SCREEN(points, windows, width, height) CHECK(CGSizeEqualToSize(ShackPlayDefaultScreen(points, windows), CGSizeMake(width, height)))
    SCREEN(CGSizeMake(1180, 820), NO, 1152, 800);
    SCREEN(CGSizeMake(1194, 834), NO, 1144, 800);
    SCREEN(CGSizeMake(1376, 1032), NO, 1112, 832);   // 13-inch iPad Pro
    SCREEN(CGSizeMake(1032, 1376), NO, 1112, 832);   // held upright
    SCREEN(CGSizeMake(874, 402), NO, 1408, 648);     // the old fixed size
    SCREEN(CGSizeMake(1180, 820), YES, 1472, 1024);  // room for a game's window (test_play_setup.m has these)
    SCREEN(CGSizeMake(1376, 1032), YES, 1416, 1064);
    SCREEN(CGSizeMake(744, 1133), YES, 1512, 992);   // iPad mini
    SCREEN(CGSizeMake(874, 402), YES, 1808, 832);
    SCREEN(CGSizeMake(667, 375), YES, 1640, 920);    // iPhone SE

    CHECK(ShackPlayPoolMB(896, 1024) == 896 && ShackPlayPoolMB(896, 928) == 896 && ShackPlayPoolMB(896, 912) == 880);
    CHECK(ShackPlayPoolMB(896, 640) == 608);   // room for MOTORSLICE Demo's 601
    CHECK(ShackPlayPoolMB(512, 1024) == 512 && ShackPlayPoolMB(512, 544) == 512 && ShackPlayPoolMB(896, 0) == 896);
    // Beside a program at 0x140000000: Onimusha's 587 MB, Advent NEON's few
    CHECK(ShackPlayPoolFitsBeside(0x119000000, 1024u << 20, 0x140000000, 0x249f0000) && ShackPlayPoolFitsBeside(0x11d000000, 1024u << 20, 0x140000000, 0x249f0000));
    CHECK(!ShackPlayPoolFitsBeside(0x129000000, 1024u << 20, 0x140000000, 0x249f0000) && ShackPlayPoolFitsBeside(0x129000000, 1024u << 20, 0x140000000, 16u << 20));
    CHECK(!ShackPlayPoolFitsBeside(0, 0, 0x140000000, 16u << 20) && !ShackPlayPoolFitsBeside(0x131000000, 640u << 20, 0x140000000, 16u << 20));
    // Its pool: all that is free below a big one, less the slack; Advent NEON's stays 512.
    CHECK(ShackPlayPoolBesideMB(0x119000000, 0x140000000, 0x249f0000) == 592 && ShackPlayPoolBesideMB(0x11d000000, 0x140000000, 0x249f0000) == 528);
    CHECK(ShackPlayPoolBesideMB(0x119000000, 0x140000000, 16u << 20) == 512 && ShackPlayPoolBesideMB(0x120000000, 0x140000000, 0x249f0000) == 512);
    CHECK(ShackPlayPoolBesideMB(0, 0x140000000, 0x249f0000) == 512 && ShackPlayPoolBesideMB(0x141000000, 0x140000000, 0x249f0000) == 512);
    CHECK(ShackPlayPoolBesideMB(0x119000000, 0x170000000, 0x9000000) == 896);
    CHECK(ShackPlayPoolIsShort(0) && ShackPlayPoolIsShort(640) && ShackPlayPoolIsShort(832) && !ShackPlayPoolIsShort(928) && !ShackPlayPoolIsShort(1024));

    // A game on an external drive is told of less video memory, unless its options name a size.
    CHECK([ShackPlayDriveOptions(nil, nil) isEqual:@"MACSHACK_VRAM=2048 "] && [ShackPlayDriveOptions(@"A=1", nil) isEqual:@"MACSHACK_VRAM=2048 A=1"]);
    CHECK([ShackPlayDriveOptions(@"A=1 MACSHACK_VRAM=4096", nil) isEqual:@"A=1 MACSHACK_VRAM=4096"]);
    // And of still less once the drive was lost under it.
    NSString *lost = [NSTemporaryDirectory() stringByAppendingFormat:@"macshack-lost-%d", getpid()];
    [NSFileManager.defaultManager createDirectoryAtPath:lost withIntermediateDirectories:YES attributes:nil error:NULL];
    CHECK([ShackPlayDriveOptions(@"A=1", lost) isEqual:@"MACSHACK_VRAM=2048 A=1"] && !ShackPlayDriveDropped(nil));
    CHECK(ShackPlayDriveDropped(lost) && !ShackPlayDriveDropped(lost) && [ShackPlayDriveOptions(@"A=1", lost) isEqual:@"MACSHACK_VRAM=1024 A=1"]);
    CHECK([ShackPlayDriveOptions(@"MACSHACK_VRAM=4096", lost) isEqual:@"MACSHACK_VRAM=4096"]);
    [NSFileManager.defaultManager removeItemAtPath:lost error:NULL];
    NSString *vram = [NSTemporaryDirectory() stringByAppendingPathComponent:@"macshack-vram.cfg"];
    for (NSArray<NSString *> *c in @[@[@"2048", @"vram-mb = 2048\n"], @[@"99", @""], @[@"99999", @""], @[@"lots", @""]]) {
        apply([@"MACSHACK_VRAM=" stringByAppendingString:c[0]], vram);
        CHECK([[NSString stringWithContentsOfFile:vram encoding:NSUTF8StringEncoding error:NULL] ?: @"" isEqual:c[1]]);
    }
    [NSFileManager.defaultManager removeItemAtPath:vram error:NULL];

    #define DISPLAY(display, chosen, pixels, width, height) \
        CHECK(CGSizeEqualToSize(ShackPlayDisplayScreen(display, CGSizeMake(1376, 1032), chosen, pixels), CGSizeMake(width, height)))
    CGSize tv = CGSizeMake(3840, 2160), monitor = CGSizeMake(2560, 1440), wide = CGSizeMake(3440, 1440);
    DISPLAY(tv, CGSizeZero, 1280 * 720, 1280, 720);
    DISPLAY(monitor, CGSizeZero, ShackPlayDisplayPixels(monitor), 2560, 1440);   // all of it
    DISPLAY(tv, CGSizeZero, ShackPlayDisplayPixels(tv), 2560, 1440);
    DISPLAY(wide, CGSizeZero, ShackPlayDisplayPixels(wide), 3440, 1440);
    DISPLAY(CGSizeMake(1920, 1080), CGSizeZero, ShackPlayDisplayPixels(CGSizeMake(1920, 1080)), 1920, 1080);
    DISPLAY(monitor, CGSizeZero, 1920 * 1080, 1920, 1080);
    DISPLAY(tv, CGSizeZero, 2560 * 1440, 2560, 1440);
    DISPLAY(wide, CGSizeZero, 2560 * 1440, 2960, 1240);
    DISPLAY(CGSizeMake(1920, 1080), CGSizeZero, 2560 * 1440, 1920, 1080);   // never more than it has
    DISPLAY(monitor, CGSizeMake(1112, 832), 1, 1280, 720);                  // this iPad's shape: as many pixels, the monitor's
    DISPLAY(monitor, CGSizeMake(1600, 900), 1, 1600, 900);                  // chosen for itself
    DISPLAY(wide, CGSizeMake(1600, 900), 1, 1600, 900);

    NSString *unity = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString], *exe = [unity stringByAppendingPathComponent:@"Game.exe"];
    [NSFileManager.defaultManager createDirectoryAtPath:[unity stringByAppendingPathComponent:@"Game_Data"] withIntermediateDirectories:YES attributes:nil error:NULL];
    #define UNITY(program, args, screen) ShackPlayUnityArguments(program, args, screen, @"1416x1064", unity)
    CHECK(UNITY(exe, nil, @"1416x1064") == nil);                                                                  // the screen it always had
    CHECK(![UNITY([unity stringByAppendingPathComponent:@"Other.exe"], @"-x", @"1920x1080") containsString:@"screen"]);   // not Unity
    CHECK([UNITY(exe, @"-x", @"1920x1080") isEqual:@"-x -screen-width 1920 -screen-height 1080"]);                // a TV
    CHECK([UNITY(exe, nil, @"1920x1080") isEqual:@"-screen-width 1920 -screen-height 1080"]);                     // it ended too soon: again
    ShackPlayRememberScreen(@"1920x1080", unity);
    CHECK([UNITY(exe, @"-x", @"1920x1080") isEqual:@"-x"]);                                                       // again: the player's choice holds
    CHECK([UNITY(exe, nil, @"1416x1064") isEqual:@"-screen-width 1416 -screen-height 1064"]);                     // and back
    CHECK([UNITY(exe, @"-screen-width 800", @"1416x1064") isEqual:@"-screen-width 800"]);                         // its own arguments
    CHECK([UNITY(exe, nil, @"1416x1064") containsString:@"1416"]);                                                // a short run on the device,
    CHECK([UNITY(exe, nil, @"1920x1080") containsString:@"1920"]);                                                // then the TV again
    CHECK([UNITY(exe, nil, @"1416x1064") containsString:@"1416"]);                                                // and the device
    [NSFileManager.defaultManager removeItemAtPath:unity error:NULL];

    NSString *config = [NSTemporaryDirectory() stringByAppendingPathComponent:@"macshack-game-test.cfg"];
    NSDictionary *r = apply(@"MACSHACK_SCREEN=1280x720 MACSHACK_SCALING=fill MACSHACK_FPS=max MTL_HUD_ENABLED=1 MADEIRA_FEX_AVX=1", config);
    CHECK([r[@"screen"] isEqual:@"1280x720"] && [r[@"scaling"] isEqual:@"fill"] && [r[@"fpsMode"] isEqual:@0] && !r[@"hud"]);
    CHECK([gEnv isEqual:(@{@"MADEIRA_FEX_AVX": @"1", @"MTL_HUD_ENABLED": @"1"})]);
    CHECK(![NSFileManager.defaultManager fileExistsAtPath:config]);
    for (NSArray *c in @[@[@"30", @3], @[@"40", @4], @[@"60", @1], @[@"uncapped", @2]])
        CHECK([apply([@"MACSHACK_FPS=" stringByAppendingString:c[0]], nil)[@"fpsMode"] isEqual:c[1]]);

    // What MacShack does not know is ignored: the game starts with its defaults.
    r = apply(@"MACSHACK_SCREEN=banana MACSHACK_SCREEN=100x100 MACSHACK_FPS=17 MACSHACK_SCALING=zoom MACSHACK_FUTURE=1 =x novalue -novid", config);
    CHECK(r.count == 0 && gEnv.count == 0);

    r = apply(@"MACSHACK_SYNC=madsync MACSHACK_BIGRESERVE=1 MACSHACK_NVIDIA=1 DXMT_METALFX_SPATIAL_SWAPCHAIN=1 DXMT_CONFIG=d3d11.metalSpatialUpscaleFactor=1.5", config);
    NSString *written = [NSString stringWithContentsOfFile:config encoding:NSUTF8StringEncoding error:nil];
    CHECK([written isEqual:@"inproc-sync = 1\noversize-reserve = 1\nmetalfx-upscale = 1.5\n"]);
    CHECK([gEnv[@"MADEIRA_CFG_GAME"] isEqual:config]);
    CHECK([gEnv[@"DXMT_CONFIG"] isEqual:@"d3d11.metalSpatialUpscaleFactor=1.5;dxgi.customDeviceId=2544"]);
    CHECK([gEnv[@"DXMT_ENABLE_NVEXT"] isEqual:@"1"] && [gEnv[@"DXMT_WSI_MONITOR_IDENTITY"] isEqual:@"1"] && [gEnv[@"DXMT_WSI_MODE_TABLE"] isEqual:@"1"]);
    CHECK([gEnv[@"DXMT_METALFX_SPATIAL_SWAPCHAIN"] isEqual:@"1"]);

    apply(@"MACSHACK_VULKAN=1", config);
    CHECK([[NSString stringWithContentsOfFile:config encoding:NSUTF8StringEncoding error:nil] isEqual:@"vulkan = moltenvk\n"]);
    CHECK(apply(@"MACSHACK_VULKAN=0", config) && !gEnv.count && ![NSFileManager.defaultManager fileExistsAtPath:config]);

    apply(@"MACSHACK_SYNC=wine", config);   // the settings went back: last run's file goes
    CHECK([gEnv isEqual:@{@"MADEIRA_FASTSYNC": @"0"}] && ![NSFileManager.defaultManager fileExistsAtPath:config]);

    // DLSS through MetalFX is D3DMetal's, an NVIDIA card by DXMT's means is DXMT's: each does nothing on the other engine.
    NSString *cards = @"MACSHACK_NVIDIA=1 D3DM_ENABLE_METALFX=1";
    apply(cards, nil);
    CHECK(!gEnv[@"D3DM_ENABLE_METALFX"] && [gEnv[@"DXMT_CONFIG"] isEqual:@"dxgi.customDeviceId=2544"]);
    setenv("MACSHACK_ENGINE", "d3dm", 1);
    apply(cards, nil);
    CHECK([gEnv isEqual:(@{@"D3DM_ENABLE_METALFX": @"1", @"DXMT_ENABLE_NVEXT": @"1"})]);
    apply(@"D3DM_ENABLE_METALFX=0", nil);
    CHECK(!gEnv.count);
    unsetenv("MACSHACK_ENGINE");
    apply(@"MACSHACK_OLDNVIDIA=1 MADEIRA_D3D9=native", nil);
    CHECK([gEnv isEqual:(@{@"MADEIRA_D3D9": @"native", @"DXMT_CONFIG": @"d3d9.customVendorId=10de;d3d9.customDeviceId=0292;"
                           "d3d9.customDeviceDesc=\"NVIDIA GeForce 7900 GS\";d3d9.customDriver=nv4_disp.dll"})]);

    // Unreal Engine 5.8's allocator, by its name in the game: one piece of 48 GB is kept free for it. 5.8 has the name in 8-bit
    // text (its own Shipping player, 5.8.4), the versions before it in UTF-16 (a Development build, 5.6.1).
    NSString *binned3 = @"FMallocBinned3 Attempt to free an unrecognized small block %p", *binned2 = @"FMallocBinned2 Attempt to free an unrecognized block %p";
    NSString *shipping = @"Garden/Binaries/Win64/Garden-Win64-Shipping.exe", *block = @"MACSHACK_BIGBLOCK=1 ";
    for (NSData *name in @[bit8(binned3), bit16(binned3)]) {
        NSDictionary *garden = @{@"Garden.exe": bit8(@"Garden"), shipping: name, @"Garden/Content/Paks/Garden.pak": bit8(@"pak")};
        CHECK([added(garden, shipping, nil) isEqual:block] && [gSaid containsString:@"Garden-Win64-Shipping.exe"]);
        CHECK([added(garden, @"Garden.exe", @"MACSHACK_FPS=30") isEqual:@"MACSHACK_BIGBLOCK=1 MACSHACK_FPS=30"]);   // Unreal's start program
        for (NSString *own in @[@"MACSHACK_FPS=30 MACSHACK_BIGBLOCK=0", @"MACSHACK_BIGBLOCK=1"]) CHECK([added(garden, shipping, own) isEqual:own]);   // the player's word
    }
    CHECK(added(@{@"Garden.exe": bit8(@"Garden"), shipping: bit16(binned2)}, @"Garden.exe", nil) == nil);   // 4.22 to 5.7
    CHECK([gSaid containsString:@"Garden-Win64-Shipping.exe"]);   // what was looked at, for the report
    // Its Development builds, which many small games come as, have both by the engine's version: 5.8 is the first to use it. So
    // has a Shipping build that its maker gave a plain name.
    NSString *development = @"Garden/Binaries/Win64/Garden.exe", *both = [binned2 stringByAppendingString:binned3];
    for (NSArray *c in @[@[made(4, 27), @NO], @[made(5, 7), @NO], @[made(5, 8), @YES], @[made(5, 10), @YES], @[made(1, 9), @NO], @[bit8(@""), @NO], @[[made(5, 8) subdataWithRange:NSMakeRange(0, 10)], @NO]])
        for (NSData *names in @[bit8(both), bit16(both)]) {
            NSMutableData *program = [names mutableCopy];
            [program appendData:c[0]];
            CHECK([added(@{development: program}, development, nil) isEqual:block] == [c[1] boolValue]);
        }
    // A game without C++ code runs in Unreal's own player, which lies in Engine.
    CHECK([added(@{@"Garden.exe": bit8(@"Garden"), @"Garden/Content/Paks/Garden.pak": bit8(@"pak"), @"Engine/Binaries/Win64/UnrealGame-Win64-Shipping.exe": bit8(binned3)},
                 @"Garden.exe", nil) isEqual:block]);
    // Only the game's own program counts, and only in Unreal's folders: not the engine's tools, nor a game of another kind.
    CHECK(added(@{@"Garden.exe": bit8(@"Garden"), shipping: bit16(binned2), @"Engine/Binaries/Win64/CrashReportClient-Win64-Shipping.exe": bit8(binned3)}, @"Garden.exe", nil) == nil);
    CHECK(added(@{@"Game-Shipping.exe": bit8(binned3)}, @"Game-Shipping.exe", nil) == nil && !gSaid.length && added(@{}, @"Gone.exe", @"MACSHACK_FPS=30").length == 15);

    // Whatever its program holds: the engine's log says that it refused this game such a block. From then on the game has it.
    NSString *(^started)(NSString *) = ^(NSString *name) { return [NSString stringWithFormat:@"[main-exe] open_dll_file('/private/var/AppGroup/1/LocalGames/%@/pfx/dosdevices/c:/Games/Game/Garden.exe') = 0x0\n[jit-pool] ...\n", name]; };
    NSString *refused = @"[jumbo#1] +0ms tid=1 wtid=002c peb=0x1 nrip=0x7 grip=0x0 size=0xc00000000 (49152 MB) hint=0x0 -> 0x0 st=0xc0000017 | granted=0 MB ok=0 fail=1\n";
    NSString *given = @"[jumbo#1] +0ms tid=1 wtid=002c peb=0x1 nrip=0x7 grip=0x0 size=0xc00000000 (49152 MB) hint=0x0 -> 0x7400000000 st=0x0 | granted=49152 MB ok=1 fail=0\n";
    NSString *smaller = @"[jumbo#1] +0ms tid=1 wtid=002c peb=0x1 nrip=0x7 grip=0x0 size=0x4000000000 (262144 MB) hint=0x0 -> 0x0 st=0xc0000017 | granted=0 MB ok=0 fail=1\n";
    NSDictionary *plain = @{@"Garden.exe": bit8(@"Garden")};
    NSArray *logs = @[@[@[started(@"Garden"), refused], @YES],
                      @[@[started(@"Garden"), started(@"Garden"), refused, started(@"Garden"), started(@"Other"), refused, started(@"Other")], @YES],
                      @[@[started(@"Other"), refused, started(@"Garden"), given, smaller, started(@"Garden 2"), refused, started(@"My Garden"), refused], @NO],
                      @[@[refused, started(@"Garden")], @NO], @[@[@""], @NO]];
    for (NSArray *c in logs) {
        game(plain, [c[0] componentsJoinedByString:@""]);
        CHECK(tokensBy(nil, @"Garden.exe", nil) == nil);   // a device without room for the block refuses it to every game
        CHECK([tokens(@"Garden.exe", nil) isEqual:block] == [c[1] boolValue] && (gSaid.length != 0) == [c[1] boolValue]);
        [bit8(started(@"Garden")) writeToFile:[gFolder stringByAppendingPathComponent:@"madeira-log.txt"] atomically:NO];   // the log began anew
        CHECK([tokens(@"Garden.exe", @"MACSHACK_FPS=30") hasPrefix:block] == [c[1] boolValue]);
        CHECK([tokens(@"Garden.exe", @"MACSHACK_BIGBLOCK=0") isEqual:@"MACSHACK_BIGBLOCK=0"] && tokensBy(nil, @"Garden.exe", nil) == nil);
    }
    game(plain, @"");
    [NSFileManager.defaultManager removeItemAtPath:[gFolder stringByAppendingPathComponent:@"madeira-log.txt"] error:nil];   // Play's first start
    CHECK(tokens(@"Garden.exe", nil) == nil);
    [NSFileManager.defaultManager removeItemAtPath:gFolder error:nil];

    // Godot's section, in the header of its programs only; the word further on is anybody's
    NSString *godot = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    NSMutableData *program = [NSMutableData dataWithLength:8192];
    CHECK([program writeToFile:godot atomically:NO] && !ShackPlayIsGodot(godot));
    [program replaceBytesInRange:NSMakeRange(6000, 3) withBytes:"pck"];
    CHECK([program writeToFile:godot atomically:NO] && !ShackPlayIsGodot(godot));
    [program replaceBytesInRange:NSMakeRange(0x2d8, 5) withBytes:"pck.x"];
    CHECK([program writeToFile:godot atomically:NO] && !ShackPlayIsGodot(godot));
    [program replaceBytesInRange:NSMakeRange(0x2d8, 5) withBytes:"pck\0\0"];
    CHECK([program writeToFile:godot atomically:NO] && ShackPlayIsGodot(godot));
    [bit8(@"MZ") writeToFile:godot atomically:NO];
    CHECK(!ShackPlayIsGodot(godot) && !ShackPlayIsGodot(nil) && !ShackPlayIsGodot(@"/no such file"));
    [NSFileManager.defaultManager removeItemAtPath:godot error:nil];

    apply(@"MACSHACK_BIGBLOCK=1", config);   // before the emulator's own area, which then is 4 GB instead of 16
    CHECK([[NSString stringWithContentsOfFile:config encoding:NSUTF8StringEncoding error:nil] isEqual:@"jumbo-mb = 49152\njumbo-first = 1\narena-mb = 4096\n"]);
    CHECK([gEnv isEqual:(@{@"MADEIRA_CAGE_RELEASE": @"1", @"MADEIRA_CFG_GAME": config})]);
    apply(@"MACSHACK_BIGBLOCK=1 MADEIRA_CAGE_RELEASE=0", nil);
    CHECK([gEnv[@"MADEIRA_CAGE_RELEASE"] isEqual:@"0"]);
    apply(@"MACSHACK_BIGBLOCK=0", config);
    CHECK(!gEnv.count && ![NSFileManager.defaultManager fileExistsAtPath:config]);

    if (!gFailed) printf("play options ok\n");
    return gFailed;
}
