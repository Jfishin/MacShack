#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

// A TV or monitor on the device, by cable or AirPlay (iOS 27 or later): the game's picture fills it, and the device keeps
// the touch controls and the island menu. Without a game the screen is iOS's, as for any app. Main thread.

// For this run: `moved` gets the view that fills the screen each time one connects or changes its size, nil when it goes.
// `controller` must stay in its window for the run: the screen is asked for in its name.
void PlayDisplayStart(UIViewController *controller, void (^moved)(UIView *_Nullable view));
// Before the game's size is chosen, off the main thread: a connected screen takes a moment to come up, and nothing comes while
// JIT is set up. About 0.3 s without one. What it found, for the report.
NSString *PlayDisplayWait(void);
UIView *_Nullable PlayDisplayView(void);
CGSize PlayDisplayPixels(void);   // zero without one
NSInteger PlayGameHz(void);       // of the screen the picture is on

NS_ASSUME_NONNULL_END
