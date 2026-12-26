// The two apps' names, as built and as SideStore or AltStore renames them (host/ShackPlay.h):
// clang -fobjc-arc -Ihost host/probe/test_play_names.m -framework Foundation -o /tmp/t && /tmp/t
#import "ShackPlay.h"

static void same(NSString *a, NSString *b) { if (![a isEqualToString:b]) { NSLog(@"%@ is not %@", a, b); exit(1); } }

int main(void) {
    @autoreleasepool {
        for (NSString *team in @[@"", @".ABCDE12345"]) {
            NSString *macshack = [@"com.example.macshack" stringByAppendingString:team], *play = [@"com.example.macshack.play" stringByAppendingString:team];
            same(ShackPlayMacShackID(macshack), macshack);
            same(ShackPlayMacShackID(play), macshack);
            same(ShackPlayBundleID(macshack), play);
            same(ShackPlayGroup(macshack), [@"group.com.example.macshack" stringByAppendingString:team]);
            same(ShackPlayMacShackScheme(macshack), @"com.example.macshack");   // the Info.plists' schemes are not renamed
            same(ShackPlayScheme(macshack), @"com.example.macshack.play");
        }
        puts("play names ok");
    }
    return 0;
}
