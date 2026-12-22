// GameKit exists on iOS and this shim re-exports it; it adds the Mac-only controller that puts Game Center's screens in a
// window (Resident Evil Village). ponytail: it opens nothing and says so, as macOS does when a screen cannot be shown.
#import "../AppKit/ShackAppKit.h"

@interface GKDialogController : NSResponder
@property (nonatomic, weak) id parentWindow;
@end
@implementation GKDialogController
+ (GKDialogController *)sharedDialogController { static GKDialogController *d; static dispatch_once_t o; dispatch_once(&o, ^{ d = [self new]; }); return d; }
- (BOOL)presentViewController:(id)viewController {
    fprintf(stderr, "[GameKit] the game asked for a Game Center screen (%s): not shown\n", object_getClassName(viewController));
    return NO;
}
- (void)dismiss:(id)sender {}
@end
