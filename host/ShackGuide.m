#import "ShackGuide.h"
#import <GameController/GameController.h>

static void (^g_pressed)(NSString *);

// MacShack's on-screen pad: its STEAM button acts by itself (TouchControls.swift), and one press must not do two things.
static BOOL onScreen(GCController *pad) { return [NSStringFromClass(pad.class) isEqualToString:@"ShackTouchPadController"]; }

static void take(GCController *pad) {
    if (onScreen(pad)) return;
    GCControllerButtonInput *home = pad.extendedGamepad.buttonHome;
    if (!home) return;
    void (^pressed)(NSString *) = g_pressed;
    home.preferredSystemGestureState = pressed ? GCSystemGestureStateDisabled : GCSystemGestureStateEnabled;
    home.pressedChangedHandler = !pressed ? nil : ^(GCControllerButtonInput *button, float value, BOOL down) {
        if (down) dispatch_async(dispatch_get_main_queue(), ^{ pressed(@"Guide"); });   // a Mac game may have moved the pad's handlers to a queue of its own
    };
    NSLog(@"[MacShack] Guide button of %@: %@", pad.vendorName, pressed ? @"asked for" : @"left to iOS");
}

// Two buttons pressed together count once both are up again: pressed down, the game would keep them down behind Steam's menu,
// and the app that comes to the front would see them too.
static BOOL letGo(BOOL *together, BOOL a, BOOL b) {
    if (a && b) *together = YES;
    if (a || b || !*together) return NO;
    *together = NO;
    return YES;
}

// Read, not handled: a game may have the handlers of its pad and keyboard for itself.
static BOOL keys, buttons;
static void poll(void) {
    GCKeyboardInput *k = GCKeyboard.coalescedKeyboard.keyboardInput;
    BOOL shift = [k buttonForKeyCode:GCKeyCodeLeftShift].isPressed || [k buttonForKeyCode:GCKeyCodeRightShift].isPressed;
    if (letGo(&keys, shift, [k buttonForKeyCode:GCKeyCodeTab].isPressed)) g_pressed(@"Shift+Tab");
    BOOL view = NO, menu = NO;
    for (GCController *pad in GCController.controllers) {
        GCExtendedGamepad *g = onScreen(pad) ? nil : pad.extendedGamepad;
        BOOL v = g.buttonOptions.isPressed, m = g.buttonMenu.isPressed;
        if (v && m) { view = menu = YES; break; }   // both on one pad; one each on two players' pads are not
        if (buttons) { view |= v; menu |= m; }      // and until that one lets go of both
    }
    if (letGo(&buttons, view, menu)) g_pressed(@"View+Menu");
}

void ShackGuideWatch(void (^pressed)(NSString *)) {
    static id observer;
    if (!observer) observer = [NSNotificationCenter.defaultCenter addObserverForName:GCControllerDidConnectNotification object:nil
        queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) { if (g_pressed) take(n.object); }];
    if (!pressed && !g_pressed) return;
    g_pressed = [pressed copy];
    keys = buttons = NO;
    static NSTimer *timer;
    if (!pressed) { [timer invalidate]; timer = nil; }
    else if (!timer) {
        timer = [NSTimer timerWithTimeInterval:1.0 / 60 repeats:YES block:^(NSTimer *t) { poll(); }];
        [NSRunLoop.mainRunLoop addTimer:timer forMode:NSRunLoopCommonModes];
    }
    for (GCController *pad in GCController.controllers) take(pad);
}
