#import "PlayDisplay.h"

static UIWindow *gWindow;   // on the screen
static void (^gMoved)(UIView *);
static id gRegistration;
static __weak UIViewController *gController;   // the device's
static NSString *gText;
static UILabel *gNote;
static BOOL gIdle;   // idleTimerDisabled before

UIView *PlayDisplayView(void) { return gWindow.rootViewController.view; }
CGSize PlayDisplayPixels(void) { UIScreen *s = ShackDisplayScene().screen; return s ? s.nativeBounds.size : CGSizeZero; }
NSInteger PlayGameHz(void) { return ShackGameScreen().maximumFramesPerSecond; }

static void leave(void) {
    if (!gWindow) return;
    [gNote removeFromSuperview];
    gMoved(nil);   // the picture leaves before its window goes
    gWindow.hidden = YES;
    gWindow = nil;
    UIApplication.sharedApplication.idleTimerDisabled = gIdle;
}

@interface PlayDisplaySceneDelegate : UIResponder <UIWindowSceneDelegate>
@end
@implementation PlayDisplaySceneDelegate
- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)options {
    if (!gMoved || gWindow) return;
    gWindow = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
    gWindow.rootViewController = [UIViewController new];
    gWindow.rootViewController.view.backgroundColor = UIColor.blackColor;
    gWindow.hidden = NO;   // never key: keyboard and pads stay with the device's window
    gIdle = UIApplication.sharedApplication.idleTimerDisabled;
    UIApplication.sharedApplication.idleTimerDisabled = YES;   // nobody touches the device now, and its lock ends the picture
    gMoved(PlayDisplayView());
    if (!gText) return;
    gNote = [UILabel new];   // on the device, black but for the touch controls; for a moment
    gNote.text = gText;
    gNote.textColor = UIColor.grayColor;
    gNote.font = [UIFont systemFontOfSize:17 weight:UIFontWeightMedium];
    [gNote sizeToFit];
    UIView *here = gController.view;
    gNote.center = CGPointMake(CGRectGetMidX(here.bounds), CGRectGetMidY(here.bounds));
    [here insertSubview:gNote atIndex:0];
    [UIView animateWithDuration:1 delay:20 options:0 animations:^{ gNote.alpha = 0; } completion:nil];
}
- (void)windowScene:(UIWindowScene *)scene didUpdateEffectiveGeometry:(UIWindowSceneGeometry *)old {
    if (gWindow.windowScene != scene || CGRectEqualToRect(gWindow.frame, scene.screen.bounds)) return;
    gWindow.frame = scene.screen.bounds;
    [gWindow layoutIfNeeded];
    gMoved(PlayDisplayView());
}
- (void)sceneDidDisconnect:(UIScene *)scene {
    if (gWindow.windowScene && gWindow.windowScene != scene) return;
    leave();
}
@end

void PlayDisplayStart(UIViewController *controller, NSString *note, void (^moved)(UIView *)) {
    if (gRegistration) return;
    gMoved = [moved copy];
    gController = controller;
    gText = note;
    if (@available(iOS 27.0, *)) {
        UISceneConfiguration *c = [[UISceneConfiguration alloc] initWithName:@"Display" sessionRole:UIWindowSceneSessionRoleExternalDisplayNonInteractive];
        c.delegateClass = PlayDisplaySceneDelegate.class;
        gRegistration = [controller registerSceneAccessory:[UISceneAccessory externalNonInteractiveSceneAccessoryWithConfiguration:c]];
    }
}

void PlayDisplayStop(void) {
    leave();
    gMoved = nil;
    if (@available(iOS 27.0, *)) if (gRegistration) [gController unregisterSceneAccessory:gRegistration];
    gRegistration = nil;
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
