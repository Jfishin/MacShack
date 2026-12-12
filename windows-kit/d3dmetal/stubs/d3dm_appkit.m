// Stands in for the 3 macOS-only symbols D3DMetal imports (AppKit NSScreen/NSAlert, CoreAnalytics).
// D3DMetal's AppKit load command is rewritten to point here.
#import <UIKit/UIKit.h>

// NSColorSpace as D3DMetal uses it: -CGColorSpace only.
@interface D3DMColorSpace : NSObject
@end
@implementation D3DMColorSpace
- (CGColorSpaceRef)CGColorSpace {
    static CGColorSpaceRef space;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ space = CGColorSpaceCreateWithName(kCGColorSpaceDisplayP3); });   // iPad/iPhone panels are P3
    return space;
}
@end

@interface NSScreen : NSObject
@end
@implementation NSScreen
+ (NSArray *)screens { return @[ [self mainScreen] ]; }
+ (instancetype)mainScreen { static NSScreen *s; static dispatch_once_t o; dispatch_once(&o, ^{ s = [NSScreen new]; }); return s; }
- (CGRect)frame { return UIScreen.mainScreen.bounds; }          // points, as on macOS; pixels = frame x backingScaleFactor
- (CGRect)visibleFrame { return UIScreen.mainScreen.bounds; }
- (CGFloat)backingScaleFactor { return UIScreen.mainScreen.nativeScale; }
- (id)colorSpace { return [D3DMColorSpace new]; }
- (NSString *)localizedName { return @"Built-in Display"; }
- (NSDictionary *)deviceDescription { return @{@"NSScreenNumber": @1, @"NSDeviceSize": [NSValue valueWithCGSize:UIScreen.mainScreen.bounds.size]}; }
- (NSInteger)maximumFramesPerSecond { return UIScreen.mainScreen.maximumFramesPerSecond; }
- (CGFloat)maximumPotentialExtendedDynamicRangeColorComponentValue {
    if (@available(iOS 16.0, *)) return MAX(UIScreen.mainScreen.potentialEDRHeadroom, 1.0);
    return 1.0;
}
- (CGFloat)maximumExtendedDynamicRangeColorComponentValue {
    if (@available(iOS 16.0, *)) return MAX(UIScreen.mainScreen.currentEDRHeadroom, 1.0);
    return 1.0;
}
- (CGFloat)maximumReferenceExtendedDynamicRangeColorComponentValue { return 1.0; }
// Anything else NSScreen has that D3DMetal asks for: logged once per selector and answered with 0/nil, not an
// exception (an uncaught one ends the whole app, Wine and all).
- (NSMethodSignature *)methodSignatureForSelector:(SEL)sel {
    return [super methodSignatureForSelector:sel] ?: [NSMethodSignature signatureWithObjCTypes:"@@:"];
}
- (void)forwardInvocation:(NSInvocation *)inv {
    NSLog(@"D3DM NSScreen stub: -%@ not implemented, answered 0", NSStringFromSelector(inv.selector));
    NSUInteger len = inv.methodSignature.methodReturnLength;
    if (len) { void *zero = calloc(1, len); [inv setReturnValue:zero]; free(zero); }
}
@end

@interface NSAlert : NSObject
@property(copy) NSString *messageText, *informativeText;
@end
@implementation NSAlert
- (id)addButtonWithTitle:(NSString *)t { return nil; }
- (NSInteger)runModal {
    NSLog(@"D3DM NSAlert: %@ — %@", self.messageText, self.informativeText);
    return 1000; // NSAlertFirstButtonReturn
}
@end


// macOS-only Metal/CA selectors D3DMetal calls (full list: notes/macos_only_metal_selectors.txt).
// Hints only on macOS; no-ops are correct on iOS. NSObject category so it covers AGX* device + CAMetalLayer classes.
@interface NSObject (D3DMiOSMetalCompat)
@end
@implementation NSObject (D3DMiOSMetalCompat)
- (void)setShouldMaximizeConcurrentCompilation:(BOOL)v {}
- (BOOL)shouldMaximizeConcurrentCompilation { return NO; }
- (void)setDisplaySyncEnabled:(BOOL)v {}
- (BOOL)displaySyncEnabled { return YES; }
@end

// D3DMetal's _confstr import is rebound here (tools/rebind_import.py). iOS returns "" for
// _CS_DARWIN_USER_CACHE_DIR; D3DMetal then puts its shader cache at /d3dm/... (unwritable) and dereferences the
// unopened cache. Answer with the app's Library/Caches/ instead (trailing '/', as macOS's confstr gives it).
size_t d3dmcfs(int name, char *buf, size_t len) {
    size_t n = confstr(name, buf, len);
    if (n || name != _CS_DARWIN_USER_CACHE_DIR) return n;
    NSString *caches = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject;
    const char *s = [caches stringByAppendingString:@"/"].fileSystemRepresentation;
    if (buf && len) strlcpy(buf, s, len);
    return strlen(s) + 1;
}

// Madeira's macdrv view_create_metal_view hands back the CAMetalLayer itself (enough for DXMT); D3DMetal treats it
// as CrossOver's metal NSView and asks it for -layer (and -frame, which CALayer has). The layer is its own layer.
#import <QuartzCore/QuartzCore.h>
@interface CAMetalLayer (D3DMViewCompat)
@end
@implementation CAMetalLayer (D3DMViewCompat)
- (CALayer *)layer { return self; }
@end
