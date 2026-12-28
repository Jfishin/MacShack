#import "PlayOptions.h"
#import "ShackPlay.h"
#import <sys/mman.h>

CGSize ShackPlayDefaultScreen(CGSize p, BOOL windows) { return ShackPlayScreenAt(p, windows ? 1500 * 1000 : 1280 * 720); }

static double shape(CGSize s) { return MAX(s.width, s.height) / MAX(MIN(s.width, s.height), 1); }
double ShackPlayDisplayPixels(CGSize display) { return display.width * display.height * MIN(1, pow(1440 / display.height, 2)); }
CGSize ShackPlayDisplayScreen(CGSize display, CGSize device, CGSize chosen, double pixels) {
    if (chosen.width > 0 && chosen.height > 0) {
        if (fabs(shape(chosen) / shape(device) - 1) > 0.02) return chosen;
        pixels = chosen.width * chosen.height;
    }
    return pixels >= display.width * display.height ? display : ShackPlayScreenAt(display, pixels);
}

size_t ShackPlayPoolMB(size_t wanted, size_t held) { return held && held < wanted + 32 ? held - 32 : wanted; }
BOOL ShackPlayPoolIsShort(size_t held) { return held < 928; }
BOOL ShackPlayPoolFitsBeside(uintptr_t held, size_t heldSize, uintptr_t image, size_t imageSize) {
    const size_t pool = 512u << 20;
    return heldSize && (held + pool <= image || image + imageSize + pool <= held + heldSize);
}
BOOL ShackPlayImageIsBig(size_t imageSize) { return imageSize > 128u << 20; }   // Madeira's own line between the two
size_t ShackPlayPoolBesideMB(uintptr_t held, uintptr_t image, size_t imageSize) {
    if (!ShackPlayImageIsBig(imageSize) || !held || held >= image) return 512;
    return MAX(512, ShackPlayPoolMB(896, (image - held) >> 20));
}

static NSString *screenMemory(NSString *folder) { return [folder stringByAppendingPathComponent:@"macshack-screen.txt"]; }
void ShackPlayRememberScreen(NSString *screen, NSString *folder) {
    [screen writeToFile:screenMemory(folder) atomically:YES encoding:NSUTF8StringEncoding error:NULL];
}
NSString *ShackPlayUnityArguments(NSString *exe, NSString *arguments, NSString *screen, NSString *usual, NSString *folder) {
    BOOL data = NO;   // <Game>_Data beside <Game>.exe
    if (![NSFileManager.defaultManager fileExistsAtPath:[exe.stringByDeletingPathExtension stringByAppendingString:@"_Data"] isDirectory:&data] || !data) return arguments;
    NSString *last = [NSString stringWithContentsOfFile:screenMemory(folder) encoding:NSUTF8StringEncoding error:NULL] ?: usual;
    if ([last isEqualToString:screen]) return arguments;
    ShackPlayRememberScreen(@"unknown", folder);   // until this run has lasted: a short one may save the new size or not
    NSArray<NSString *> *wh = [screen componentsSeparatedByString:@"x"];
    if (wh.count != 2 || [arguments containsString:@"-screen-width"]) return arguments;
    NSString *ask = [NSString stringWithFormat:@"-screen-width %@ -screen-height %@", wh[0], wh[1]];
    return arguments.length ? [NSString stringWithFormat:@"%@ %@", arguments, ask] : ask;
}

void ShackPlayApplyOptions(NSString *tokens, NSMutableDictionary *request, NSString *configPath,
                           void (*set)(const char *, const char *)) {
    NSMutableArray<NSString *> *config = [NSMutableArray array], *dxmt = [NSMutableArray array];
    const char *engine = getenv("MACSHACK_ENGINE");   // set before (runGame)
    BOOL d3dMetal = engine && !strcmp(engine, "d3dm");
    NSDictionary<NSString *, NSNumber *> *fps = @{@"60": @1, @"max": @0, @"uncapped": @2, @"30": @3, @"40": @4};
    for (NSString *token in [tokens ?: @"" componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]) {
        NSRange eq = [token rangeOfString:@"="];
        if (eq.location == NSNotFound || eq.location == 0) continue;
        NSString *name = [token substringToIndex:eq.location], *value = [token substringFromIndex:eq.location + 1];
        if ([name isEqualToString:@"MACSHACK_SCREEN"]) {
            NSArray<NSString *> *wh = [value componentsSeparatedByString:@"x"];
            int w = wh.count == 2 ? wh[0].intValue : 0, h = wh.count == 2 ? wh[1].intValue : 0;
            if (w >= 320 && w <= 4096 && h >= 240 && h <= 4096) request[@"screen"] = [NSString stringWithFormat:@"%dx%d", w, h];   // Madeira's limits
        } else if ([name isEqualToString:@"MACSHACK_SCALING"]) {
            if ([@[@"fill", @"stretch"] containsObject:value]) request[@"scaling"] = value;
        } else if ([name isEqualToString:@"MACSHACK_FPS"]) {
            if (fps[value]) request[@"fpsMode"] = fps[value];
        } else if ([name isEqualToString:@"MACSHACK_SYNC"]) {   // Madeira's Settings > Sync engine, for this game
            if ([value isEqualToString:@"madsync"]) [config addObject:@"inproc-sync = 1"];
            else if ([value isEqualToString:@"wine"]) set("MADEIRA_FASTSYNC", "0");   // its per-game "Fast synchronization" off
        } else if ([name isEqualToString:@"MACSHACK_BIGRESERVE"]) {
            if ([value isEqualToString:@"1"]) [config addObject:@"oversize-reserve = 1"];
        } else if ([name isEqualToString:@"MACSHACK_VRAM"]) {
            if (value.intValue >= 512 && value.intValue <= 8192) [config addObject:[NSString stringWithFormat:@"vram-mb = %d", value.intValue]];
        } else if ([name isEqualToString:@"MACSHACK_SWAP"]) {
            if (value.intValue < 1024 || value.intValue > 16384) continue;
            set("MADEIRA_SWAP_FILE", ShackPlaySwapFile().fileSystemRepresentation);
            set("MADEIRA_SWAP_MB", @(value.intValue).stringValue.UTF8String);
            set("MADEIRA_SWAP_COVERAGE", "broad");
        } else if ([name isEqualToString:@"MACSHACK_BIGBLOCK"]) {
            // Madeira's three lines for such a game: the block first, then its x86 emulator's own area, 4 GB of it and not 16,
            // which else takes a quarter of the only place with room. That leaves 3 GB for everything else, Metal's memory, too,
            // so the 8 GB Madeira keeps for a web browser are not kept. The variable is Madeira's own switch for that, but hands
            // them over only when a Windows program finds no room, and never to Metal: with it, Play refuses them to the
            // engine from the start (ShackPlayEngineMap).
            if (![value isEqualToString:@"1"]) continue;
            [config addObjectsFromArray:@[@"jumbo-mb = 49152", @"jumbo-first = 1", @"arena-mb = 4096"]];
            set("MADEIRA_CAGE_RELEASE", "1");
        } else if ([name isEqualToString:@"MACSHACK_NVIDIA"]) {   // Madeira's "Report an NVIDIA GPU" (its LibraryBCD), DXMT's own way
            if (![value isEqualToString:@"1"] || d3dMetal) continue;
            for (NSString *on in @[@"DXMT_ENABLE_NVEXT", @"DXMT_WSI_MONITOR_IDENTITY", @"DXMT_WSI_MODE_TABLE"]) set(on.UTF8String, "1");
            [dxmt addObject:@"dxgi.customDeviceId=2544"];
        } else if ([name isEqualToString:@"MACSHACK_OLDNVIDIA"]) {   // its "Older NVIDIA card (Direct3D 9)" (LibraryBCD, D3D9Identity)
            if ([value isEqualToString:@"1"])
                [dxmt addObjectsFromArray:@[@"d3d9.customVendorId=10de", @"d3d9.customDeviceId=0292",
                                            @"d3d9.customDeviceDesc=\"NVIDIA GeForce 7900 GS\"", @"d3d9.customDriver=nv4_disp.dll"]];
        } else if ([name isEqualToString:@"D3DM_ENABLE_METALFX"]) {
            // D3DMetal's own switch: it answers a game's DLSS (nvngx.dll) with MetalFX. The second is what CrossOver turns on
            // with it: here it makes Windows' list of graphics cards name an NVIDIA one, too. DXMT would take it for itself.
            if (![value isEqualToString:@"1"] || !d3dMetal) continue;
            set("D3DM_ENABLE_METALFX", "1");
            set("DXMT_ENABLE_NVEXT", "1");
        } else if ([name isEqualToString:@"DXMT_CONFIG"]) {
            if (!value.length) continue;
            [dxmt insertObject:value atIndex:0];
            // Direct3D 12 (madeira-d3d12) reads the factor from the config file, not from DXMT's options.
            NSString *factor = @"d3d11.metalSpatialUpscaleFactor=";
            for (NSString *option in [value componentsSeparatedByString:@";"])
                if ([option hasPrefix:factor]) [config addObject:[@"metalfx-upscale = " stringByAppendingString:[option substringFromIndex:factor.length]]];
        } else if (![name hasPrefix:@"MACSHACK_"]) {
            set(name.UTF8String, value.UTF8String);
        }
    }
    if (dxmt.count) set("DXMT_CONFIG", [dxmt componentsJoinedByString:@";"].UTF8String);
    if (!configPath) return;
    if (!config.count) { [NSFileManager.defaultManager removeItemAtPath:configPath error:nil]; return; }
    if ([[[config componentsJoinedByString:@"\n"] stringByAppendingString:@"\n"] writeToFile:configPath atomically:YES encoding:NSUTF8StringEncoding error:nil])
        set("MADEIRA_CFG_GAME", configPath.fileSystemRepresentation);
}

// Whether this Unreal program sets aside 48 GB of address space in one piece before anything else, as FMallocBinned3 does, the
// memory allocator of Unreal Engine 5.8 and later: refused, the game waits forever, without a picture (a game from itch.io,
// iPad 12-25). 5.8 has the name in 8-bit text, the versions before it in UTF-16. A Shipping build has it only when it uses that
// allocator; a Development build has all of them and uses its version's.
static BOOL ReservesBigBlock(NSString *program) {
    NSData *data = [NSData dataWithContentsOfFile:program options:NSDataReadingMappedAlways error:nil];
    if (!data) return NO;
    BOOL (^has)(NSStringEncoding) = ^BOOL(NSStringEncoding encoding) {
        return [data rangeOfData:[@"FMallocBinned3" dataUsingEncoding:encoding] options:0 range:NSMakeRange(0, data.length)].length != 0;
    };
    if (!has(NSUTF8StringEncoding) && !has(NSUTF16LittleEndianStringEncoding)) return NO;
    if ([program.lastPathComponent.lowercaseString containsString:@"-shipping"]) return YES;
    // The engine's version is the program's own, in its version resource: after the mark of its fixed part and that part's version.
    NSRange mark = [data rangeOfData:[NSData dataWithBytes:"\xbd\x04\xef\xfe" length:4] options:NSDataSearchBackwards range:NSMakeRange(0, data.length)];
    uint16_t version[2] = {0, 0};   // minor, major
    if (mark.length && data.length - mark.location >= 12) [data getBytes:version range:NSMakeRange(mark.location + 8, 4)];
    return version[1] == 5 && version[0] >= 8;
}

// Whether the engine refused such a block to the game with the data folder `folder`, by its log: the refusal, and before it the
// line that names the program it was for, in that folder's prefix.
static BOOL WasRefusedBigBlock(NSString *folder, NSString *log) {
    NSData *data = [NSData dataWithContentsOfFile:log options:NSDataReadingMappedAlways error:nil];
    NSData *(^bytes)(const char *) = ^(const char *words) { return [NSData dataWithBytes:words length:strlen(words)]; };
    NSRange (^last)(NSData *, NSUInteger) = ^(NSData *words, NSUInteger end) {
        return [data rangeOfData:words options:NSDataSearchBackwards range:NSMakeRange(0, end)];
    };
    NSData *refused = bytes("(49152 MB) hint=0x0 -> 0x0 st=0xc0000017"), *program = bytes("[main-exe] open_dll_file('"), *close = bytes("')");
    NSData *own = bytes([NSString stringWithFormat:@"/%@/pfx/dosdevices/", folder.lastPathComponent].fileSystemRepresentation);
    for (NSRange r = data ? last(refused, data.length) : NSMakeRange(0, 0); r.length; ) {
        NSRange from = last(program, r.location);
        if (!from.length) return NO;
        NSRange to = [data rangeOfData:close options:0 range:NSMakeRange(from.location, r.location - from.location)];
        if (to.length && [data rangeOfData:own options:0 range:NSMakeRange(from.location, to.location - from.location)].length) return YES;
        r = last(refused, from.location);
    }
    return NO;
}

NSString *ShackPlayOptionsFor(NSString *exe, NSString *options, NSString *folder, NSString *log, void (^say)(NSString *)) {
    if ([options containsString:@"MACSHACK_BIGBLOCK="]) return options;
    // <Project>/Binaries/Win64/<Project>-Win64-Shipping.exe, or Unreal's small start program beside <Project>.
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *beside = exe.stringByDeletingLastPathComponent, *win64 = @"Binaries/Win64";
    NSMutableArray<NSString *> *programs = [NSMutableArray array];
    if ([beside hasSuffix:[@"/" stringByAppendingString:win64]]) [programs addObject:exe];
    else for (NSString *project in [fm contentsOfDirectoryAtPath:beside error:nil]) {
        NSString *inside = [[beside stringByAppendingPathComponent:project] stringByAppendingPathComponent:win64];
        for (NSString *name in [fm contentsOfDirectoryAtPath:inside error:nil])   // Engine has the engine's own tools, and the player of a game without C++ code
            if ([name.pathExtension.lowercaseString isEqualToString:@"exe"] && (![project isEqualToString:@"Engine"] || [name hasPrefix:@"UnrealGame"]))
                [programs addObject:[inside stringByAppendingPathComponent:name]];
    }
    NSString *why = nil, *known = [folder stringByAppendingPathComponent:@"macshack-bigblock"];
    for (NSString *program in programs)
        if (ReservesBigBlock(program)) { why = [@"FMallocBinned3 in " stringByAppendingString:program.lastPathComponent]; break; }
    if (!why && log && ([fm fileExistsAtPath:known] || WasRefusedBigBlock(folder, log))) {
        [fm createFileAtPath:known contents:nil attributes:nil];   // the log doesn't keep it
        why = @"the engine refused this game one before";
    }
    if (!why) {
        if (programs.count) say([@"no 48 GB block for " stringByAppendingString:[[programs valueForKey:@"lastPathComponent"] componentsJoinedByString:@", "]]);
        return options;
    }
    say([@"48 GB block: " stringByAppendingString:why]);
    return [@"MACSHACK_BIGBLOCK=1 " stringByAppendingString:options ?: @""];
}

static NSString *const kDropped = @"macshack-drive-dropped.txt", *const kAgain = @"And once more";
static int timesDropped(NSString *folder) {
    NSString *file = folder ? [NSString stringWithContentsOfFile:[folder stringByAppendingPathComponent:kDropped] encoding:NSUTF8StringEncoding error:NULL] : nil;
    return !file ? 0 : [file containsString:kAgain] ? 2 : 1;
}
NSString *ShackPlayDriveOptions(NSString *options, NSString *folder) {
    int dropped = timesDropped(folder);
    if (![options containsString:@"MACSHACK_VRAM="])
        options = [dropped ? @"MACSHACK_VRAM=1024 " : @"MACSHACK_VRAM=2048 " stringByAppendingString:options ?: @""];
    if (dropped > 1 && ![options containsString:@"MACSHACK_SWAP="]) options = [@"MACSHACK_SWAP=8192 " stringByAppendingString:options];
    return options;
}
int ShackPlayDriveDropped(NSString *folder) {
    int dropped = timesDropped(folder) + 1;
    if (!folder || dropped > 2) return 0;
    NSString *words = @"The external drive was lost while this game ran: MacShack gives it 1 GB of graphics memory, not 2. Delete this file to undo that.\n";
    if (dropped == 2) words = [words stringByAppendingFormat:@"%@: it gets a swap file on the device, too.\n", kAgain];
    return [words writeToFile:[folder stringByAppendingPathComponent:kDropped] atomically:YES encoding:NSUTF8StringEncoding error:NULL] ? dropped : 0;
}
NSString *ShackPlaySwapFile(void) { return [NSTemporaryDirectory() stringByAppendingPathComponent:@"macshack-windows-swap.bin"]; }
size_t ShackPlaySwapMB(size_t wanted, size_t available) {
    size_t most = available > 10240 ? MIN(wanted, available - 10240) : 0;
    return most < 1024 ? 0 : most;
}

void *ShackPlayEngineMap(void *at, size_t size, int protection, int flags, int file, off_t offset) {
    // Madeira's "[cage] holdback": 8 GB less 64 KB. Refused, it goes on without ("holdback reserve FAILED" in its log). With it,
    // an Unreal Engine 5.8 game ran for 86 s (iPad, 12-25): then no addresses were left for Metal, it returned nothing, and
    // D3DMetal crashed using it, with 3.7 of 12 GB of memory in use.
    if (at == (void *)0x7200000000 && size == 0x1ffff0000 && protection == PROT_NONE) { errno = ENOMEM; return MAP_FAILED; }
    return mmap(at, size, protection, flags, file, offset);
}
