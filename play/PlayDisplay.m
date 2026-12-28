#import "PlayDisplay.h"

// Never key: keyboard and pads stay with the device's window, also when MacShack's desktop there is clicked.
@interface PlayDisplayWindow : UIWindow
@end
@implementation PlayDisplayWindow
- (BOOL)canBecomeKeyWindow { return NO; }
@end

static UIWindow *gWindow;   // on the screen
static void (^gMoved)(UIView *);
static id gRegistration;
static __weak UIViewController *gController;   // the device's
static BOOL gIdle;   // idleTimerDisabled before
static BOOL gAway;   // another app has the screen: the picture waits in gWindow, or it would show on the device first when this app is back

static BOOL gTurns;
static void (^gKept)(UIView *);   // PlayDisplayKeep's
static UIViewController *gKeeper;
static BOOL gBorrowed;
static void askTurn(void) {
    for (UIWindow *w in ShackDeviceScene().windows) [w.rootViewController setNeedsUpdateOfSupportedInterfaceOrientations];
}

#ifdef PLAY_DISPLAY_TEST   // the simulator offers apps no such screen: a view of the check's (host/probe/test_desktop_on_screen.swift)
static UIView *gTest;
UIView *PlayDisplayView(void) { return gWindow ? gTest : nil; }
#else
UIView *PlayDisplayView(void) { return gWindow.rootViewController.view; }
#endif
CGSize PlayDisplayPixels(void) { UIScreen *s = ShackDisplayScene().screen; return s ? s.nativeBounds.size : CGSizeZero; }
NSInteger PlayGameHz(void) { return ShackGameScreen().maximumFramesPerSecond; }

// Not for a game that was up before the screen came: it would take the turned device's size.
UIInterfaceOrientationMask PlayDisplayOrientations(void) {
    BOOL phone = UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPhone;
    return phone && gWindow && gTurns ? UIInterfaceOrientationMaskAllButUpsideDown : UIInterfaceOrientationMaskLandscape;
}
void PlayDisplayLetTurn(void) { gTurns = YES; askTurn(); }

static void leave(void) {
    if (!gWindow) return;
    gMoved(nil);   // the picture leaves before its window goes
    gWindow.hidden = YES;
    gWindow = nil;
    gAway = NO;
    askTurn();
    UIApplication.sharedApplication.idleTimerDisabled = gIdle;
}

// In front, by the app's state or its scene on the device: the first alone was not enough while a screen went.
static BOOL inFront(void) {
    return UIApplication.sharedApplication.applicationState == UIApplicationStateActive || ShackDeviceScene().activationState == UISceneActivationStateForegroundActive;
}
static void lookAgain(double seconds) {   // still without the screen by then: it was unplugged
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ if (gAway && inFront()) leave(); });
}
static void waitForScreen(void) {
    gAway = YES;
    gWindow.hidden = YES;
    lookAgain(1);   // unplugged with Play in front, a game went on without a picture anywhere (iPad, 2026-12-28)
}
static void lost(UIScene *scene) {
    if (!gWindow || gAway || (gWindow.windowScene && gWindow.windowScene != scene)) return;
    if (inFront()) leave(); else waitForScreen();
}

@interface PlayDisplaySceneDelegate : UIResponder <UIWindowSceneDelegate>
@end
@implementation PlayDisplaySceneDelegate
- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)options {
    if (!gMoved || (gWindow && !gAway)) return;
    if (gAway) {
        gAway = NO;
        gWindow.windowScene = (UIWindowScene *)scene;
        gWindow.frame = gWindow.windowScene.screen.bounds;
        gWindow.hidden = NO;
        [gWindow layoutIfNeeded];
        gMoved(PlayDisplayView());   // its size or rate may be another now
        return;
    }
    gWindow = [[PlayDisplayWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
    gWindow.rootViewController = [UIViewController new];
    gWindow.rootViewController.view.backgroundColor = UIColor.blackColor;
    gWindow.hidden = NO;
    gIdle = UIApplication.sharedApplication.idleTimerDisabled;
    UIApplication.sharedApplication.idleTimerDisabled = YES;   // nobody touches the device now, and its lock ends the picture
    gMoved(PlayDisplayView());
    askTurn();
}
- (void)windowScene:(UIWindowScene *)scene didUpdateEffectiveGeometry:(UIWindowSceneGeometry *)old {
    if (gWindow.windowScene != scene || CGRectEqualToRect(gWindow.frame, scene.screen.bounds)) return;
    gWindow.frame = scene.screen.bounds;
    [gWindow layoutIfNeeded];
    gMoved(PlayDisplayView());
}
@end

static void give(void (^to)(UIView *)) {   // the screen stays up
    if (gWindow && gMoved) gMoved(nil);
    gTurns = NO;
    gMoved = to;
    if (gWindow) gMoved(PlayDisplayView());
    askTurn();
}

void PlayDisplayStart(UIViewController *controller, void (^moved)(UIView *)) {
    if (gRegistration) {
        if (!gKept || gBorrowed) return;
        gBorrowed = YES;
        give([moved copy]);
        return;
    }
    gMoved = [moved copy];
    gController = controller;
    static dispatch_once_t once;
    dispatch_once(&once, ^{   // back in front, the screen comes about 0.2 s later (iPad, 12-26); after 2 s it was unplugged meanwhile
        [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
            if (gAway) lookAgain(2);
        }];
        [NSNotificationCenter.defaultCenter addObserverForName:UISceneDidDisconnectNotification object:nil queue:nil usingBlock:^(NSNotification *n) {
            if ([((UIScene *)n.object).session.role isEqualToString:UIWindowSceneSessionRoleExternalDisplayNonInteractive]) lost(n.object);
        }];
    });
#ifdef PLAY_DISPLAY_TEST
    gRegistration = @"test";
    return;
#endif
    if (@available(iOS 27.0, *)) {
        UISceneConfiguration *c = [[UISceneConfiguration alloc] initWithName:@"Display" sessionRole:UIWindowSceneSessionRoleExternalDisplayNonInteractive];
        c.delegateClass = PlayDisplaySceneDelegate.class;
        gRegistration = [controller registerSceneAccessory:[UISceneAccessory externalNonInteractiveSceneAccessoryWithConfiguration:c]];
    }
}

void PlayDisplayStop(void) {
    BOOL kept = gKept && gController == gKeeper;
    if (kept && !gBorrowed) return;   // nobody else has it
    gBorrowed = NO;
    if (kept) { give(gKept); return; }
    leave();
    gTurns = NO;
    gMoved = nil;
#ifndef PLAY_DISPLAY_TEST
    if (@available(iOS 27.0, *)) if (gRegistration) [gController unregisterSceneAccessory:gRegistration];
#endif
    gRegistration = nil;
    if (gKept) PlayDisplayStart(gKeeper, gKept);
}

void PlayDisplayKeep(UIViewController *controller, void (^moved)(UIView *)) {
    BOOL idle = !gBorrowed && (!gRegistration || gController == gKeeper);
    gKept = nil;
    if (idle) PlayDisplayStop();
    gKept = [moved copy];
    gKeeper = controller;
    if (idle && gKept) PlayDisplayStart(controller, gKept);
}

// iOS offers the screen only to an app in front, and says nothing before (neither the registration nor UIScreen.captured, iPad
// 12-26). The main thread stands still for up to a second while Play starts, and the screen comes right after. So: `calm`
// seconds in front without such a stop.
NSString *PlayDisplayWait(double calm) {
    if (!gRegistration) return @"no external screens before iOS 27";
    __block BOOL up, active;
    CFAbsoluteTime start = CFAbsoluteTimeGetCurrent(), now = start, quiet = 0;
    while (now - start < 4) {
        dispatch_sync(dispatch_get_main_queue(), ^{
            up = gWindow != nil;
            active = ShackDeviceScene().activationState == UISceneActivationStateForegroundActive;
        });
        CFAbsoluteTime asked = now;
        now = CFAbsoluteTimeGetCurrent();
        if (!active || !quiet || now - asked > 0.1) quiet = now;
        if (up || (active && now - quiet > calm)) break;
        usleep(20000);
    }
    return [NSString stringWithFormat:@"external screen %@ (%.2f s)", up ? @"up" : @"none", now - start];
}

#ifdef PLAY_DISPLAY_TEST
UIWindow *PlayDisplayTestWindow(UIWindowScene *scene) { return [[PlayDisplayWindow alloc] initWithWindowScene:scene]; }
void PlayDisplayTest(UIView *view) {
    if (!view) { leave(); return; }
    gTest = view;
    gWindow = view.window;
    if (gMoved) gMoved(view);
}
void PlayDisplayTestLost(void) { waitForScreen(); }
#endif
