// Mac check of the game start MacShack and MacShack Play share (host/ShackGameLaunch.m): a game's .args, the arguments as
// its log shows them (an Epic game's exchange code and account masked), the virtual pad's identity.
//   clang -fobjc-arc -Ihost host/ShackGameLaunch.m host/probe/test_game_launch.m -framework Foundation \
//     -Wl,-undefined,dynamic_lookup -o /tmp/t && /tmp/t
// expect `game launch ok` (the rest of the file needs the iOS host; nothing here calls it).
#import "ShackGameLaunch.h"
#import "ShackLoader.h"

static void check(BOOL ok, const char *what) {
    if (!ok) { fprintf(stderr, "FAIL: %s\n", what); exit(1); }
}

int main(void) {
    @autoreleasepool {
        NSFileManager *fm = NSFileManager.defaultManager;
        NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
        [fm createDirectoryAtPath:[dir stringByAppendingPathComponent:@"Unity.app/Contents/Resources/Data"] withIntermediateDirectories:YES attributes:nil error:NULL];
        [fm createDirectoryAtPath:[dir stringByAppendingPathComponent:@"Plain.app/Contents/MacOS"] withIntermediateDirectories:YES attributes:nil error:NULL];
        BOOL watch = YES; int jit = 0, trace = 0;
        // The arguments line of the game's log: an Epic Mac game's exchange code masked (Heroic's launch through legendary).
        // The account's id and display name are masked too, a name with spaces whole (an argument with spaces is
        // quoted).
        NSString *shown = ShackLaunchArgsForLog(@[@"-AUTH_LOGIN=unused", @"-AUTH_PASSWORD=SECRET", @"-AUTH_TYPE=exchangecode", @"-epicusername=Some Name",
                                                  @"-epicuserid=0123abcd", @"-epiclocale=en"]);
        check([shown isEqual:@"-AUTH_LOGIN=unused -AUTH_PASSWORD=<masked> -AUTH_TYPE=exchangecode \"-epicusername=<masked>\" -epicuserid=<masked> -epiclocale=en"],
              "the log's arguments: -AUTH_PASSWORD, -epicusername (with its spaces) and -epicuserid masked");
        check([ShackLaunchArgsForLog(@[@"-epicusername=Name", @"-windowed"]) isEqual:@"-epicusername=<masked> -windowed"], "a one-word display name masked");
        // No .args yet: Unity's flags for a Unity game, written so the user can edit them; nothing for other games.
        NSString *unity = [dir stringByAppendingPathComponent:@"Unity.args"], *plain = [dir stringByAppendingPathComponent:@"Plain.args"];
        check([ShackGuestArgs(unity, &watch, &jit, &trace) isEqual:(@[@"-stdout", @"-FullStdOutLogOutput", @"-nosplash"])] && !watch && !jit && !trace, "Unity defaults");
        check([[NSString stringWithContentsOfFile:unity encoding:NSUTF8StringEncoding error:NULL] hasPrefix:@"-stdout\n"], "Unity defaults written");
        check([ShackGuestArgs(plain, &watch, &jit, &trace) isEqual:@[]], "no defaults for a non-Unity game");
        // MacShack's tokens are applied and stripped; spaces and blank lines go.
        [@"  --shack-watch\n-windowed \n\n--shack-jit-mb=256\n--shack-env=SHACK_TEST_ENV=a=b\n--shack-gputrace=5\n--shack-jit-mb=4\n"
            writeToFile:plain atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        check([ShackGuestArgs(plain, &watch, &jit, &trace) isEqual:@[@"-windowed"]], "tokens stripped");
        check(watch && trace == 5, "--shack-watch and --shack-gputrace=5");
        check(jit == 128, "a JIT size outside 16-1024 falls back to 128 (the last token wins)");
        check(!strcmp(getenv("SHACK_TEST_ENV") ?: "", "a=b"), "--shack-env sets the variable");
        [@"--shack-gputrace\n--shack-jit-mb=256\n" writeToFile:plain atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        check([ShackGuestArgs(plain, &watch, &jit, &trace) isEqual:@[]] && trace == -1 && jit == 256, "GPU traces on request, JIT size");
        // A launch from Steam carries Steam's arguments, no .args file read or written. MacShack's own options work in
        // Steam's launch options too: read and stripped, the game's own passed on.
        NSString *never = [dir stringByAppendingPathComponent:@"Never.args"];
        watch = NO; jit = 7; trace = 7;
        check([ShackLaunchArgs(@{@"args": @[@"-x", @"--shack-watch", @"--shack-gputrace=5"], @"argsFile": never}, &watch, &jit, &trace) isEqual:@[@"-x"]] &&
              watch && !jit && trace == 5 && ![fm fileExistsAtPath:never], "Steam's arguments, MacShack's options in them read and stripped");
        check([ShackLaunchArgs(@{@"args": @[@"-x"]}, &watch, &jit, &trace) isEqual:@[@"-x"]] && !watch && !jit && !trace,
              "Steam's arguments without MacShack's options: as they are, every option off");
        [@"-windowed\n" writeToFile:plain atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        check([ShackLaunchArgs(@{@"argsFile": plain}, &watch, &jit, &trace) isEqual:@[@"-windowed"]], "else the game's .args");
        // Steam's arguments with MacShack's known fix for the game: the fix's options replace Steam's, its tokens are read.
        NSArray *fixed = ShackLaunchArgs(@{@"args": @[@"--rendering-driver", @"opengl3", @"--verbose", @"-x"],
                                          @"fixArgs": @[@"--rendering-driver", @"metal", @"--rendering-method", @"forward_plus", @"--shack-jit-mb=64"]}, &watch, &jit, &trace);
        check([fixed isEqual:(@[@"--verbose", @"-x", @"--rendering-driver", @"metal", @"--rendering-method", @"forward_plus"])] && jit == 64,
              "a known fix replaces Steam's option and its value");
        check([ShackLaunchArgs(@{@"args": @[@"-x"], @"fixArgs": @[]}, &watch, &jit, &trace) isEqual:@[@"-x"]], "no fix: Steam's arguments as given");
        check([ShackLaunchArgs(@{@"args": @[@"--shack-env=SHACK_TEST_FIX=0", @"-x"], @"fixArgs": @[@"--shack-env=SHACK_TEST_FIX=1"]}, &watch, &jit, &trace) isEqual:@[@"-x"]] &&
              !strcmp(getenv("SHACK_TEST_FIX") ?: "", "1"), "a fix of variables only: set, over Steam's own, and Steam's arguments as given (Dome Keeper)");
        // The pad: an SDL2 whose mappings know the 360 pad by the old id and no Xbox Wireless one gets the 360 pad.
        NSString *old = [dir stringByAppendingPathComponent:@"Titan.app"], *sdl = @"Contents/Frameworks/SDL2.framework/Versions/A";
        [fm createDirectoryAtPath:[old stringByAppendingPathComponent:sdl] withIntermediateDirectories:YES attributes:nil error:NULL];
        [@"\x7f" "ELF..5e040000000000008e02000000000000,X360 Controller,a:b0,..." writeToFile:[old stringByAppendingFormat:@"/%@/SDL2", sdl]
            atomically:YES encoding:NSASCIIStringEncoding error:NULL];
        check(!strcmp(ShackPadIdentity(old) ?: "", "xbox360"), "old SDL2: the 360 pad");
        [@"5e040000000000008e02000000000000,X360,...030000005e040000fd02000003090000,Xbox Wireless,..."
            writeToFile:[old stringByAppendingFormat:@"/%@/SDL2", sdl] atomically:YES encoding:NSASCIIStringEncoding error:NULL];
        check(!ShackPadIdentity(old), "an SDL2 that knows the Xbox Wireless pad: the default");
        check(!ShackPadIdentity([dir stringByAppendingPathComponent:@"Plain.app"]), "no SDL2: the default");
        // Godot 3 draws only with OpenGL (Brotato: no pixel format, the game quit); Godot 4 has Metal. Its version is in
        // the .pck's header: "GDPC", the pack format, then the engine's major, minor and patch (32-bit little-endian).
        NSData *(^pck)(uint32_t, uint32_t) = ^(uint32_t format, uint32_t major) {
            uint32_t h[5] = {0x43504447, format, major, 5, 0};
            return [NSData dataWithBytes:h length:sizeof h];
        };
        NSString *g3 = [dir stringByAppendingPathComponent:@"Brotato.app"], *g4 = [dir stringByAppendingPathComponent:@"Rally.app"];
        for (NSString *app in @[g3, g4])
            [fm createDirectoryAtPath:[app stringByAppendingPathComponent:@"Contents/Resources"] withIntermediateDirectories:YES attributes:nil error:NULL];
        [pck(1, 3) writeToFile:[g3 stringByAppendingPathComponent:@"Contents/Resources/Brotato.pck"] atomically:YES];
        [pck(3, 4) writeToFile:[g4 stringByAppendingPathComponent:@"Contents/Resources/Rally.pck"] atomically:YES];
        check(ShackDrawsWithOpenGL(g3), "a Godot 3 game draws with OpenGL");
        check(!ShackDrawsWithOpenGL(g4), "a Godot 4 game does not");
        check(!ShackDrawsWithOpenGL([dir stringByAppendingPathComponent:@"Plain.app"]), "nor a game with no .pck");
        [@"GDPC" writeToFile:[g4 stringByAppendingPathComponent:@"Contents/Resources/Rally.pck"] atomically:YES encoding:NSASCIIStringEncoding error:NULL];
        check(!ShackDrawsWithOpenGL(g4), "a .pck too short for a version: not counted");
        [fm createDirectoryAtPath:[dir stringByAppendingPathComponent:@"GM.app/Contents/Resources"] withIntermediateDirectories:YES attributes:nil error:NULL];
        [NSData.data writeToFile:[dir stringByAppendingPathComponent:@"GM.app/Contents/Resources/game.ios"] atomically:YES];
        check(ShackDrawsWithOpenGL([dir stringByAppendingPathComponent:@"GM.app"]), "GameMaker's Mac runner draws with OpenGL");
        [fm removeItemAtPath:dir error:NULL];
        puts("game launch ok");
    }
}
