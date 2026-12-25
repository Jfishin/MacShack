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
