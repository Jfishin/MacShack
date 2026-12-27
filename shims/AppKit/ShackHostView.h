#import "ShackAppKit.h"
/// The UIView that backs an NSWindow. Touches become mouse events, hardware keys become key events,
/// both delivered to the window's responder chain on its app thread (NSApplication's shack_deliver:).
@interface ShackHostView : UIView
@property (nonatomic, weak) NSWindow *nsWindow;
/// Attach guest content; an opt-in virtual desktop is fitted inside the physical host.
- (void)shack_setGuestView:(UIView *)view;
/// The game's picture in `display`, a view that fills a TV or monitor; nil: here. Touches here stay the game's either way. Main thread.
- (void)shack_showOn:(UIView *)display;
- (void)shack_takeKeys;
/// Shows or hides the iOS keyboard; what is typed arrives as key events, like a hardware keyboard. Main thread.
- (void)toggleKeyboard;
- (void)remote:(int)what x:(double)x y:(double)y character:(unichar)c;   // the device's controls while a TV or monitor has the picture
@end
