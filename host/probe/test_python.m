// Mac check of embedded CPython (host/ShackPython.m) against Homebrew's Python framework (brew install python@3.15; iOS
// runs python.org's 3.15): the kit's macshack_run (heroic-kit/python, gogdl from heroic-kit/python/fetch_tools.sh)
// started once, gogdl --version and SystemExit(2) side by side, a cancel, host_start_game with and without a starter,
// and HOME given to calls without touching the process's.
//   heroic-kit/python/fetch_tools.sh
//   PY=$(brew --prefix python@3.15)/Frameworks
//   clang -fobjc-arc -Ihost -F"$PY" host/ShackPython.m host/probe/test_python.m -framework Foundation -framework Python \
//     -Wl,-rpath,"$PY" -Wl,-undefined,dynamic_lookup -o /tmp/t && /tmp/t
// expect `python ok gogdl 1.4.1` (after `MacShack: Python is not started`, from a run before the start). The same in the
// iOS simulator, with python.org's framework (prep/python/fetch_python.sh) and its standard library beside the binary as
// the app has it (python/lib), UIKit linked for platform.uname():
//   SL=vendor/Python.xcframework/ios-arm64_x86_64-simulator; mkdir -p /tmp/sim/python/lib
//   rsync -a --exclude test vendor/Python.xcframework/lib/ "$SL/lib-arm64/" /tmp/sim/python/lib/
//   xcrun --sdk iphonesimulator clang -target arm64-apple-ios26.0-simulator -fobjc-arc -Ihost -F"$SL" host/ShackPython.m \
//     host/probe/test_python.m -framework Foundation -framework UIKit -framework Python -Wl,-rpath,"$PWD/$SL" \
//     -Wl,-undefined,dynamic_lookup -o /tmp/sim/t && xcrun simctl spawn booted /tmp/sim/t "$PWD"
#import "ShackPython.h"

static NSString *Run(NSString *tool, NSArray *argv, NSDictionary *env, int64_t callID, int *status) {
    int out[2];
    pipe(out);
    *status = ShackPythonRun(tool, argv, env, out[1], 2, callID);
    close(out[1]);
    NSData *data = [[NSFileHandle alloc] initWithFileDescriptor:out[0] closeOnDealloc:YES].readDataToEndOfFile;
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
}

static void Check(BOOL ok, NSString *what) {
    if (!ok) { fprintf(stderr, "FAIL: %s\n", what.UTF8String); exit(1); }
}

int main(int argc, char **argv) {
    @autoreleasepool {
        NSString *root = argc > 1 ? @(argv[1]) : NSFileManager.defaultManager.currentDirectoryPath;
        NSString *tools = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
        [NSFileManager.defaultManager createDirectoryAtPath:tools withIntermediateDirectories:YES attributes:nil error:nil];
        [@"import os, time, macshack_run\n"
          "def exit2(): raise SystemExit(2)\n"
          "def home(): print(os.environ['HOME'])\n"
          "def wait(): time.sleep(30)\n"
          "def start():\n"
          "    r = {'kind': 'mac', 'exe': '/G.app/Contents/MacOS/G', 'args': ['-x'], 'env': {'K': 'V'}, 'cwd': '/', 'prefix': None}\n"
          "    raise SystemExit(macshack_run.host_start_game(r))\n"
          writeToFile:[tools stringByAppendingPathComponent:@"shack_test_tools.py"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
        setenv("HOME", "/process-home", 1);
        NSArray *paths = @[[root stringByAppendingPathComponent:@"heroic-kit/python"], [root stringByAppendingPathComponent:@"build/heroic-kit/python"], tools];
        int status = -1;
        Check(ShackPythonRun(@"gogdl", @[@"--version"], @{}, 1, 2, 1) == 1, @"a run before the start fails");
        NSError *e = nil;
        Check(ShackPythonStart(@"/call-home", paths, &e), [NSString stringWithFormat:@"start: %@", e]);
        Check(ShackPythonStart(@"/other", @[], &e), @"a second start returns YES");

        __block NSString *version;
        __block int gogdl = -1, exit2 = -1;
        dispatch_group_t calls = dispatch_group_create();
        dispatch_group_async(calls, dispatch_get_global_queue(0, 0), ^{ int s; version = Run(@"gogdl", @[@"--version"], @{}, 2, &s); gogdl = s; });
        dispatch_group_async(calls, dispatch_get_global_queue(0, 0), ^{ int s; Run(@"shack_test_tools:exit2", @[], @{}, 3, &s); exit2 = s; });
        dispatch_group_wait(calls, DISPATCH_TIME_FOREVER);
        version = [version stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        Check(gogdl == 0 && version.length, [NSString stringWithFormat:@"gogdl --version: %d '%@'", gogdl, version]);
        Check(exit2 == 2, [NSString stringWithFormat:@"SystemExit(2) gave %d", exit2]);

        NSString *home = Run(@"shack_test_tools:home", @[], @{}, 4, &status);
        Check(status == 0 && [home isEqual:@"/call-home\n"], [NSString stringWithFormat:@"HOME in a call: %@", home]);
        Check(!strcmp(getenv("HOME"), "/process-home"), @"the process's HOME is unchanged");
        home = Run(@"shack_test_tools:home", @[], @{@"HOME": @"/own"}, 5, &status);
        Check(status == 0 && [home isEqual:@"/own\n"], [NSString stringWithFormat:@"a call's own HOME: %@", home]);

        __block int cancelled = -1;
        dispatch_group_async(calls, dispatch_get_global_queue(0, 0), ^{ int s; Run(@"shack_test_tools:wait", @[], @{}, 6, &s); cancelled = s; });
        usleep(500000);
        NSDate *start = NSDate.date;
        ShackPythonCancel(6);
        dispatch_group_wait(calls, DISPATCH_TIME_FOREVER);
        Check(cancelled == 130 && -start.timeIntervalSinceNow < 2, [NSString stringWithFormat:@"cancel gave %d", cancelled]);

        Run(@"shack_test_tools:start", @[], @{}, 7, &status);
        Check(status == 127, [NSString stringWithFormat:@"no starter gave %d", status]);
        __block NSDictionary *request;
        ShackPythonGameStarter = ^int(NSDictionary *r) { request = r; return 7; };
        Run(@"shack_test_tools:start", @[], @{}, 8, &status);
        Check(status == 7 && [request[@"args"] isEqual:@[@"-x"]] && [request[@"env"] isEqual:@{@"K": @"V"}] &&
              request[@"prefix"] == NSNull.null && [request[@"kind"] isEqual:@"mac"], [NSString stringWithFormat:@"starter: %d %@", status, request]);
        printf("python ok gogdl %s\n", version.UTF8String);
    }
    return 0;
}
