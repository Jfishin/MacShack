#import <UIKit/UIKit.h>
// A finger that code moves, for a window that no real one reaches: MacShack's desktop on a TV or monitor (DesktopOnScreen.swift).
// phase: 0 down, 1 moves, 2 up. p in the window's points. finger tells several apart. It lands in the main thread's next turn.
// NO: this iOS has no such way in.
BOOL ShackRemoteTouch(UIWindow *window, int finger, int phase, CGPoint p);
