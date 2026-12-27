#import <UIKit/UIKit.h>
// A finger that code moves, for a window that no real one reaches: MacShack's desktop on a TV or monitor (DesktopOnScreen.swift).
// It goes in as the system's touches do, beside those on the device; the window must answer YES to _usesWindowServerHitTesting
// (PlayDisplayWindow), or UIKit gives it to the device's topmost window at that place. phase: 0 down, 1 moves, 2 up. p in the window's points.
// finger tells several apart. NO: this iOS has no such way in.
BOOL ShackRemoteTouch(UIWindow *window, int finger, int phase, CGPoint p);
