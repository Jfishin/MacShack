#import "PlayOptions.h"
#import "ShackPlay.h"

CGSize ShackPlayDefaultScreen(CGSize p, BOOL windows) { return ShackPlayScreenAt(p, windows ? 1500 * 1000 : 1280 * 720); }

void ShackPlayApplyOptions(NSString *tokens, NSMutableDictionary *request, NSString *configPath,
                           void (*set)(const char *, const char *)) {
    NSMutableArray<NSString *> *config = [NSMutableArray array], *dxmt = [NSMutableArray array];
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
        } else if ([name isEqualToString:@"MTL_HUD_ENABLED"]) {
            // Metal's own switch, in the environment before the engine makes its device. Not the layer's HUD properties
            // (the request's hud): with those set, a HUD that iOS's Developer setting had turned on went away (iPad, 11-13).
            if ([value isEqualToString:@"1"]) set("MTL_HUD_ENABLED", "1");
        } else if ([name isEqualToString:@"MACSHACK_INPUT"]) {   // off: no hardware keyboard or mouse (to tell their effect apart)
            if ([value isEqualToString:@"off"]) request[@"input"] = @"off";
        } else if ([name isEqualToString:@"MACSHACK_SYNC"]) {   // Madeira's Settings > Sync engine, for this game
            if ([value isEqualToString:@"madsync"]) [config addObject:@"inproc-sync = 1"];
            else if ([value isEqualToString:@"wine"]) set("MADEIRA_FASTSYNC", "0");   // its per-game "Fast synchronization" off
        } else if ([name isEqualToString:@"MACSHACK_BIGRESERVE"]) {
            if ([value isEqualToString:@"1"]) [config addObject:@"oversize-reserve = 1"];
        } else if ([name isEqualToString:@"MACSHACK_BIGBLOCK"]) {
            // Madeira's three lines for such a game: the block first, then its x86 emulator's own area, 4 GB of it and not 16,
            // which else lies in the middle of the only place with room. About 3 GB are left beside them for all the rest, so
            // the 8 GB Madeira keeps for a web browser go to the game, too, once it needs them.
            if (![value isEqualToString:@"1"]) continue;
            [config addObjectsFromArray:@[@"jumbo-mb = 49152", @"jumbo-first = 1", @"arena-mb = 4096"]];
            set("MADEIRA_CAGE_RELEASE", "1");
        } else if ([name isEqualToString:@"MACSHACK_NVIDIA"]) {   // Madeira's "Report an NVIDIA GPU" (its LibraryBCD)
            if (![value isEqualToString:@"1"]) continue;
            for (NSString *on in @[@"DXMT_ENABLE_NVEXT", @"DXMT_WSI_MONITOR_IDENTITY", @"DXMT_WSI_MODE_TABLE"]) set(on.UTF8String, "1");
            [dxmt addObject:@"dxgi.customDeviceId=2544"];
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
// iPad 12-25). A Shipping build has the name only when it uses that allocator. A Development build has all of them and uses
// its version's; one that doesn't tell its version is left alone.
static BOOL ReservesBigBlock(NSString *program) {
    NSData *data = [NSData dataWithContentsOfFile:program options:NSDataReadingMappedAlways error:nil];
    if (!data) return NO;
    NSRange (^find)(NSString *) = ^(NSString *words) {
        return [data rangeOfData:[words dataUsingEncoding:NSUTF16LittleEndianStringEncoding] options:0 range:NSMakeRange(0, data.length)];
    };
    if (find(@"FMallocBinned3").location == NSNotFound) return NO;
    if ([program.lastPathComponent containsString:@"-Shipping"]) return YES;
    NSRange version = find(@"++UE5+Release-5.");
    if (version.location == NSNotFound) return NO;
    NSUInteger at = NSMaxRange(version);
    NSData *minor = [data subdataWithRange:NSMakeRange(at, MIN(4, data.length - at))];   // two digits
    return [[NSString alloc] initWithData:minor encoding:NSUTF16LittleEndianStringEncoding].intValue >= 8;
}

NSString *ShackPlayOptionsFor(NSString *exe, NSString *options) {
    if ([options containsString:@"MACSHACK_BIGBLOCK="]) return options;
    // <Project>/Binaries/Win64/<Project>-Win64-Shipping.exe, or Unreal's small start program beside <Project>.
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *folder = exe.stringByDeletingLastPathComponent, *win64 = @"Binaries/Win64";
    NSMutableArray<NSString *> *programs = [NSMutableArray array];
    if ([folder hasSuffix:[@"/" stringByAppendingString:win64]]) [programs addObject:exe];
    else for (NSString *project in [fm contentsOfDirectoryAtPath:folder error:nil]) {
        if ([project isEqualToString:@"Engine"]) continue;   // the engine's own tools
        NSString *inside = [[folder stringByAppendingPathComponent:project] stringByAppendingPathComponent:win64];
        for (NSString *name in [fm contentsOfDirectoryAtPath:inside error:nil])
            if ([name.pathExtension.lowercaseString isEqualToString:@"exe"]) [programs addObject:[inside stringByAppendingPathComponent:name]];
    }
    for (NSString *program in programs) if (ReservesBigBlock(program)) return [@"MACSHACK_BIGBLOCK=1 " stringByAppendingString:options ?: @""];
    return options;
}
