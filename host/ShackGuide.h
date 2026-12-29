#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// What opens Steam's menu besides the on-screen STEAM button, in both apps: `pressed` runs on the main queue with its name.
// - A controller's Guide button (Xbox, PS, Home). iOS keeps it for its own screens (Game Mode) unless an app asks, and
//   asking is a request it may refuse; so also
// - View and Menu together on a controller, and
// - Shift and Tab on a keyboard, as Steam's overlay has it on a computer.
// Any pad and keyboard, connected now or later. nil: none of it, and Guide is iOS's again. Main thread.
void ShackGuideWatch(void (^_Nullable pressed)(NSString *what));

NS_ASSUME_NONNULL_END
