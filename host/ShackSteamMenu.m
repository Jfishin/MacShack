#import "ShackSteamMenu.h"
#import "ShackGuide.h"
#import "ShackLoader.h"
#import "ShackPlay.h"
#import "ShackSteamClient.h"
#import <UIKit/UIKit.h>

// Steam's own link to the page; without an app id, the game that runs. Its web UI leaves the page when the game ends.
static NSString *const kMenu = @"steam://open/apprunningcontrols";

void ShackSteamMenuInstall(void) {
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    // Entering the foreground, not becoming active: Control Center or a notification over MacShack is no return from a game.
    [center addObserverForName:UIApplicationWillEnterForegroundNotification object:nil queue:nil usingBlock:^(NSNotification *n) {
        BOOL game = ShackSteamClientGameRunning();
        // Guide is Steam's only while its menu is up for a game; else it stays iOS's.
        ShackGuideWatch(game ? ^{ if (ShackSteamClientGameRunning()) ShackPlayShow(); } : nil);
        if (!game || ShackPlayStartsAgain()) return;
        ShackAppKitPerform(^{ NSLog(@"[MacShack] back from the game: %@ %@", kMenu, ShackAppKitOpenURL(kMenu) ? @"handed to Steam" : @"not taken: Steam has no URL handler"); });
    }];
}
