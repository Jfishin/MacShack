#import "ShackSteamMenu.h"
#import "ShackGuide.h"
#import "ShackLoader.h"
#import "ShackPlay.h"
#import "../shims/ShackScenes.h"
#import "ShackSteamClient.h"
#import <UIKit/UIKit.h>

// Steam's own link to the page; without an app id, the game that runs. Its web UI leaves the page when the game ends.
static NSString *const kMenu = @"steam://open/apprunningcontrols";

// A game can need several starts of MacShack Play (ShackPlayAgain), with MacShack in front for about 2 s before each: Steam showed for
// that long (Onimusha: Way of the Sword, iPad, 2026-12-28). This covers it. Also when MacShack leaves the front and Play may still come up
// short, for iOS shows its picture from then on the way back. Main thread.
// ponytail: on the device only; Steam on a TV or monitor still shows there meanwhile.
static void cover(BOOL on) {
    static UIWindow *window;
    if (!on) { window.hidden = YES; window = nil; return; }
    UIWindowScene *scene = ShackDeviceScene();
    if (window || !scene) return;
    window = [[UIWindow alloc] initWithWindowScene:scene];
    window.windowLevel = UIWindowLevelNormal + 2;   // over GameOverlay's
    window.backgroundColor = UIColor.blackColor;
    window.rootViewController = [UIViewController new];
    UILabel *label = [UILabel new];
    label.text = @"Starting the game…";
    label.textColor = UIColor.secondaryLabelColor;
    label.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    UIActivityIndicatorView *spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleLarge];
    [spinner startAnimating];
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[spinner, label]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 16;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    UIView *view = window.rootViewController.view;
    view.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    [view addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[[stack.centerXAnchor constraintEqualToAnchor:view.centerXAnchor], [stack.centerYAnchor constraintEqualToAnchor:view.centerYAnchor]]];
    window.hidden = NO;   // shown, never key: Steam keeps keyboard and controller focus
    // Never left over Steam: the game may end meanwhile (no Play came up), or the player be here while the next Play goes on. That
    // one says hello about 0.6 s before it takes the screen, hence the 2 s.
    UIWindow *shown = window;
    __block int here = 0;
    [NSTimer scheduledTimerWithTimeInterval:0.5 repeats:YES block:^(NSTimer *timer) {
        here = ShackPlayStartsAgain() || UIApplication.sharedApplication.applicationState == UIApplicationStateBackground ? 0 : here + 1;
        if (shown == window && (here > 4 || !ShackPlayBusy())) cover(NO);
        if (shown != window) [timer invalidate];
    }];
}

void ShackSteamMenuInstall(void) {
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center addObserverForName:UIApplicationDidEnterBackgroundNotification object:nil queue:nil usingBlock:^(NSNotification *n) { cover(ShackPlayMayStartAgain()); }];
    // Entering the foreground, not becoming active: Control Center or a notification over MacShack is no return from a game.
    [center addObserverForName:UIApplicationWillEnterForegroundNotification object:nil queue:nil usingBlock:^(NSNotification *n) {
        BOOL game = ShackSteamClientGameRunning(), again = ShackPlayStartsAgain();
        cover(again);
        // Guide (and its combos) is Steam's only while its menu is up for a game; else it stays iOS's.
        ShackGuideWatch(game ? ^(NSString *what) { if (ShackSteamClientGameRunning()) ShackPlayShow(); } : nil);
        if (!game || again) return;
        ShackAppKitPerform(^{ NSLog(@"[MacShack] back from the game: %@ %@", kMenu, ShackAppKitOpenURL(kMenu) ? @"handed to Steam" : @"not taken: Steam has no URL handler"); });
    }];
}
