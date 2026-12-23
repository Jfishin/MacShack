// Mac check: clang -fobjc-arc -Ihost host/ShackSteamSilent.m host/vendor/fishhook.c host/probe/test_steam_silent.m -framework Foundation -o /tmp/t \
//   && /tmp/t [steamui.dylib ...]   (expect "steam silent ok"; each Steam build's steamui.dylib, thin or universal, to check
// that the places silent Steam needs are found in it, e.g. from Steam.AppBundle/Steam/Contents/MacOS or a bins_osx.zip)
#import "../ShackSteamSilent.h"

static void Check(BOOL ok, NSString *what) { if (!ok) { fprintf(stderr, "FAIL: %s\n", what.UTF8String); exit(1); } }
static void Step(NSString *rest, ShackSilentStepKind kind, NSString *contains) {
    NSString *words = nil, *line = [@"GameAction [AppID 367520, ActionID 7] : " stringByAppendingString:rest];
    ShackSilentStep s = ShackSteamSilentStep(line, &words);
    Check(s.kind == kind, [@"kind of " stringByAppendingString:rest]);
    if (kind) Check(s.app == 367520 && s.action == 7, [@"ids of " stringByAppendingString:rest]);
    if (contains) Check([words containsString:contains], [NSString stringWithFormat:@"words of %@: %@", rest, words]);
}

int main(int argc, char **argv) {
    @autoreleasepool {
        // Only the two steps Steam's UI answers without asking anyone are answered.
        Step(@"LaunchApp waiting for user response to ShowInterstitials \"\"\n", ShackSilentStepAnswer, @"ShowInterstitials");
        Step(@"LaunchApp waiting for user response to CreatingProcess \"\"\n", ShackSilentStepAnswer, @"CreatingProcess");
        Step(@"LaunchApp waiting for user response to CreatingProcess \"something new\"\n", ShackSilentStepAsks, nil);
        Step(@"LaunchApp waiting for user response to ShowEula \"\"\n", ShackSilentStepAsks, @"license");
        Step(@"LaunchApp waiting for user response to ShowLaunchOption \"\"\n", ShackSilentStepAsks, @"which way");
        Step(@"LaunchApp waiting for user response to SynchronizingCloud \"cloudconflict\"\n", ShackSilentStepAsks, @"which Steam Cloud save");
        Step(@"LaunchApp waiting for user response to SynchronizingCloud \"syncfailed\"\n", ShackSilentStepAsks, @"could not sync");
        Step(@"LaunchApp waiting for user response to SynchronizingCloud \"pendingcloudsessions\"\n", ShackSilentStepAsks, @"another device");
        Step(@"LaunchApp waiting for user response to ShowGameArgs \"'-screen-width' '640'\"\n", ShackSilentStepAsks, @"launch options");
        Step(@"LaunchApp waiting for user response to SomethingNew \"\"\n", ShackSilentStepAsks, @"SomethingNew");
        Step(@"VerifyApp waiting for user response to ShowInterstitials \"\"\n", ShackSilentStepNone, nil);
        Step(@"LaunchApp changed task to SynchronizingCloud with \"\"\n", ShackSilentStepTask, @"Cloud");
        Step(@"LaunchApp changed task to Completed with \"\"\n", ShackSilentStepDone, nil);
        Step(@"LaunchApp failed with AppError_46 with \"OS Error 260\"\n", ShackSilentStepFailed, @"AppError_46, OS Error 260");
        Step(@"LaunchApp continues with user response \"CreatingProcess\"\n", ShackSilentStepNone, nil);

        // How long a step may stand still before Steam's UI is opened: never while MacShack prepares the game.
        uint32_t (^patience)(NSString *) = ^(NSString *task) {
            return ShackSteamSilentStep([NSString stringWithFormat:@"GameAction [AppID 1, ActionID 1] : LaunchApp changed task to %@ with \"\"\n", task], nil).patience;
        };
        Check(patience(@"CreatingProcess") == 0, @"no limit while the game is prepared");
        Check(patience(@"DownloadingDepots") == 0 && patience(@"VerifyingFiles") == 0, @"no limit while a game updates");
        Check(patience(@"ShowInterstitials") == 20 && patience(@"Completed") == 20 && patience(@"SomethingNew") == 20, @"quick steps");
        Check(patience(@"SynchronizingCloud") == 120 && patience(@"RunningInstallScript") == 120, @"steps that move files");

        Check(ShackSteamSilentStep(@"GameAction [AppID 1, ActionID 1] : LaunchApp waiting for user response to ShowInterstitials \"\"", nil).patience == 20, @"an answer that does not help");

        ShackSteamUIPlaces p;
        NSString *why = nil;
        Check(!ShackSteamUIFindInFile(@(argv[0]), &p, &why) && why.length, @"a file that is not steamui is refused");
        for (int i = 1; i < argc; i++) {
            NSDate *t = NSDate.date;
            Check(ShackSteamUIFindInFile(@(argv[i]), &p, &why), [NSString stringWithFormat:@"%s: %@", argv[i], why]);
            printf("%s: wait %#x-%#x, app %#x(); User.StartLogin %#x on +%#x; Apps.ContinueGameAction %#x on +%#x; %.0f ms\n", argv[i], p.waitStart, p.waitEnd, p.app, p.signIn.function, p.signIn.controller, p.goOn.function, p.goOn.controller, -t.timeIntervalSinceNow * 1000);
        }
        puts("steam silent ok");
    }
}
