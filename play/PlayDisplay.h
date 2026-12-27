#import <UIKit/UIKit.h>
#import "../shims/ShackScenes.h"

NS_ASSUME_NONNULL_BEGIN

// A TV or monitor on the device, by cable or AirPlay (iOS 27 or later): the game's picture fills it, and the device keeps
// the touch controls and the island menu. Without a game the screen is iOS's, as for any app. MacShack has its desktop, Big
// Picture and Heroic there with the same. Main thread.

// For this run: `moved` gets the view that fills the screen each time one connects or changes its size, nil when it goes.
// `controller` must stay in its window for the run: the screen is asked for in its name.
void PlayDisplayStart(UIViewController *controller, void (^moved)(UIView *_Nullable view));
void PlayDisplayStop(void);   // `moved` gets nil, and the screen is iOS's again
// The same for the app's own first screen, for longer than one run: PlayDisplayStart borrows the screen from it, and PlayDisplayStop
// gives it back. nil ends it.
void PlayDisplayKeep(UIViewController *_Nullable controller, void (^_Nullable moved)(UIView *_Nullable view));
// Before the game's size is chosen, off the main thread: a connected screen takes a moment to come up, and nothing comes while
// JIT is set up. About `calm` seconds without one (0.3 is enough in Play). What it found, for the report.
NSString *PlayDisplayWait(double calm);
UIView *_Nullable PlayDisplayView(void);
// What the device may be turned to: a phone also upright while a screen has the picture. After `moved`, its windows are asked again.
UIInterfaceOrientationMask PlayDisplayOrientations(void);
void PlayDisplayLetTurn(void);   // the program's screen has its size, whatever the device's shape is
CGSize PlayDisplayPixels(void);   // zero without one
NSInteger PlayGameHz(void);       // of the screen the picture is on

NS_ASSUME_NONNULL_END
