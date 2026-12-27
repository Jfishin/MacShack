#import "ShackGuide.h"
#import <GameController/GameController.h>

static dispatch_block_t g_pressed;

static void take(GCController *pad) {
    // Not MacShack's on-screen pad: its STEAM button acts by itself (TouchControls.swift), and one press must not do two things.
    if ([NSStringFromClass(pad.class) isEqualToString:@"ShackTouchPadController"]) return;
    GCControllerButtonInput *home = pad.extendedGamepad.buttonHome;
    if (!home) return;
    dispatch_block_t pressed = g_pressed;
    home.preferredSystemGestureState = pressed ? GCSystemGestureStateDisabled : GCSystemGestureStateEnabled;
    home.pressedChangedHandler = !pressed ? nil : ^(GCControllerButtonInput *button, float value, BOOL down) {
        if (down) dispatch_async(dispatch_get_main_queue(), pressed);   // a Mac game may have moved the pad's handlers to a queue of its own
    };
    NSLog(@"[MacShack] Guide button of %@: %@", pad.vendorName, pressed ? @"asked for" : @"left to iOS");
}

void ShackGuideWatch(dispatch_block_t pressed) {
    static id observer;
    if (!observer) observer = [NSNotificationCenter.defaultCenter addObserverForName:GCControllerDidConnectNotification object:nil
        queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) { if (g_pressed) take(n.object); }];
    if (!pressed && !g_pressed) return;
    g_pressed = [pressed copy];
    for (GCController *pad in GCController.controllers) take(pad);
}
