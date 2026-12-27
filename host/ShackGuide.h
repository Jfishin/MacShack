#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// The controller's Guide button (Xbox, PS, Home), in both apps: `pressed` runs on the main queue for each press, on any
// pad, connected now or later; nil gives the button back to iOS. iOS keeps it for its own screens unless an app asks,
// and asking is a request it may refuse. Main thread.
void ShackGuideWatch(dispatch_block_t _Nullable pressed);

NS_ASSUME_NONNULL_END
