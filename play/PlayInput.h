#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

// A hardware keyboard, mouse and trackpad in a Windows program, one to one: a key is that key and the mouse is the
// mouse, as on a PC. Nothing becomes controller input. Keys come from GameController's GCKeyboard (one callback per
// physical change, modifiers as keys, no repeat) and go to the engine as Windows virtual keys. The pointer:
//   - the program shows a cursor: its cursor goes where the iPad's pointer is over the picture (UIKit's hover and
//     pointer touches, which only arrive over Play's game view, so a click on MacShack's own controls is not the game's);
//   - the program hides its cursor (camera look): the pointer is locked and GCMouse's raw movement goes through.
// When Play stops being the active app, every key and button the program was told is down goes up.

// The Windows virtual key for a USB HID keyboard usage (GCKeyCode's raw value); 0: none. (PlayKeys.c)
int ShackPlayVirtualKey(long hidUsage);

// The game view's controller: locks the pointer while the program hides its cursor.
@interface ShackPlayController : UIViewController
@end

// Main thread, once a Windows program has the screen. `view`: Play's game view (-pictureRect: where the picture is).
void ShackPlayInputStart(UIView *view);
// The game view's pointer touches (UITouchTypeIndirectPointer): a click, a drag. `buttons`: the event's buttonMask now.
void ShackPlayInputPointerTouch(UITouch *touch, UIEventButtonMask buttons);

// The device's on-screen trackpad and keyboard while a TV or monitor has the picture (ScreenControls.swift): points of that screen's view,
// buttons 0 left and 1 right, HID keyboard usages. Main thread.
void ShackPlayRemoteMove(double dx, double dy);
void ShackPlayRemoteButton(NSInteger button, BOOL down);
void ShackPlayRemoteScroll(double dx, double dy);
void ShackPlayRemoteKey(NSInteger hidUsage, BOOL down);

// One line for Documents/Logs/play-input.txt (what the program was told: keys, pointer, pads).
void ShackPlayInputNote(NSString *line);
void ShackPlayInputLockRefused(UIView *over);
// Whether the player is on keyboard and mouse (the last input was a key or the mouse) or on touch (a finger on the
// picture): posted as ShackPlayHardwareInputChanged when it changes. Main thread.
extern NSNotificationName const ShackPlayHardwareInputChanged;
BOOL ShackPlayHardwareInputInUse(void);
void ShackPlayHardwareInputUsed(BOOL used);

NS_ASSUME_NONNULL_END
