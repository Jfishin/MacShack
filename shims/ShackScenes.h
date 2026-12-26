#ifndef SHACK_SCENES_H
#define SHACK_SCENES_H
#import <UIKit/UIKit.h>
// The app's own scene on the device, and in MacShack Play that of a TV or monitor with the game's picture
// (play/PlayDisplay.m): connectedScenes has both, in no order. Main thread.
static inline UIWindowScene *ShackSceneOf(UISceneSessionRole role) {
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes)
        if ([s.session.role isEqualToString:role] && [s isKindOfClass:UIWindowScene.class]) return (UIWindowScene *)s;
    return nil;
}
static inline UIWindowScene *ShackDeviceScene(void) { return ShackSceneOf(UIWindowSceneSessionRoleApplication); }
static inline UIWindowScene *ShackDisplayScene(void) {   // nil without a window of ours
    UIWindowScene *s = ShackSceneOf(UIWindowSceneSessionRoleExternalDisplayNonInteractive);
    return s.windows.count ? s : nil;
}
// The screen the game's picture is on.
static inline UIScreen *ShackGameScreen(void) { return (ShackDisplayScene() ?: ShackDeviceScene()).screen; }
#endif
