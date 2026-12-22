// GameKit shim (shims/GameKit): the Mac-only GKDialogController, which refuses to open a Game Center screen.
//   xcrun --sdk iphonesimulator clang -arch arm64 -mios-simulator-version-min=17.0 -fobjc-arc -framework UIKit -framework GameKit \
//     shims/GameKit/ShackGameKit.m host/probe/test_gamekit.m -o /tmp/t && xcrun simctl spawn booted /tmp/t
// Expect "gamekit ok".
#import <Foundation/Foundation.h>

@interface NSResponder : NSObject @end   // libShackAppKit's
@implementation NSResponder @end
@interface GKDialogController : NSResponder
@property (weak) id parentWindow;
+ (GKDialogController *)sharedDialogController;
- (BOOL)presentViewController:(id)viewController;
- (void)dismiss:(id)sender;
@end

static void Check(BOOL ok, const char *what) { if (!ok) { fprintf(stderr, "FAIL: %s\n", what); exit(1); } }

int main(void) {
    @autoreleasepool {
        Class c = NSClassFromString(@"GKDialogController");
        Check(c != nil, "class exists");
        GKDialogController *d = [c sharedDialogController];
        Check(d && d == [c sharedDialogController], "one shared controller");
        NSObject *window = [NSObject new];
        d.parentWindow = window;
        Check(d.parentWindow == window, "parent window kept");
        Check(![d presentViewController:[NSObject new]], "a screen is refused");
        [d dismiss:nil];
        puts("gamekit ok");
    }
}
