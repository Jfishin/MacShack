#import "PlaySteamMenu.h"
#import "MacShackPlay-Swift.h"
#import "ShackGuide.h"
#import "ShackSilence.h"
#import <UIKit/UIKit.h>

static NSURL *g_menu;
static void (^g_note)(NSString *);

BOOL PlaySteamMenuReady(void) { return g_menu != nil; }

void PlaySteamMenuOpen(void) {
    if (!g_menu || UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return;
    [UIApplication.sharedApplication openURL:g_menu options:@{} completionHandler:^(BOOL ok) {
        g_note([NSString stringWithFormat:@"Steam's menu: open MacShack: %@", ok ? @"ok" : @"FAILED"]);
    }];
}

void PlaySteamMenuStart(NSString *macshack, void (^note)(NSString *)) {
    if (g_menu) return;
    g_note = [note copy];
    g_menu = [NSURL URLWithString:[macshack stringByAppendingString:@"://steam-menu"]];
    TouchControlsView.steamAction = ^{ g_note(@"STEAM pressed on the on-screen controller"); PlaySteamMenuOpen(); };
    ShackGuideWatch(^(NSString *what) { g_note([what stringByAppendingString:@" pressed"]); PlaySteamMenuOpen(); });
    // A game with no sound of its own would be suspended behind Steam's menu, and Exit Game would never reach it. Started
    // before Play leaves the front: iOS may refuse an app that starts to play behind another one.
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center addObserverForName:UIApplicationWillResignActiveNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
        ShackSilenceStart(dispatch_get_main_queue(), ^(NSString *said) { g_note([@"behind Steam's menu, keep-alive audio: " stringByAppendingString:said]); });
    }];
    [center addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
        ShackSilenceStop();
        g_note(@"the game is in front again");
    }];
}
