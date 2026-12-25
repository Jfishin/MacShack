// Mac check: a Windows game's default screen and its launch-option settings (play/PlayOptions.m).
//   clang -fobjc-arc -Iplay -Ihost play/PlayOptions.m host/probe/test_play_options.m -framework Foundation -framework CoreGraphics -o /tmp/t && /tmp/t
// Expect `play options ok`.
#import "PlayOptions.h"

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

int main(void) {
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

    apply(@"MACSHACK_SYNC=wine", config);   // the settings went back: last run's file goes
    CHECK([gEnv isEqual:@{@"MADEIRA_FASTSYNC": @"0"}] && ![NSFileManager.defaultManager fileExistsAtPath:config]);

    if (!gFailed) printf("play options ok\n");
    return gFailed;
}
