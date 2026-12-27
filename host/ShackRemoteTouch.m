#import "ShackRemoteTouch.h"

// Given to the window itself, as UI test tools do. Touches sent through the system (-_enqueueHIDEvent: with the window's context)
// never reached a monitor's window (iPad, 12-26), though the simulator's second window got them.
@interface UITouch (ShackRemoteTouch)
- (void)setWindow:(UIWindow *)w;
- (void)setView:(UIView *)v;
- (void)setPhase:(UITouchPhase)p;
- (void)setTapCount:(NSUInteger)n;
- (void)setTimestamp:(NSTimeInterval)t;
- (void)_setLocationInWindow:(CGPoint)p resetPrevious:(BOOL)reset;
- (void)_setIsFirstTouchForView:(BOOL)first;
- (void)_setPathIndex:(NSInteger)i;
- (void)_setResponder:(UIResponder *)r;
@end
@interface UIEvent (ShackRemoteTouch)
- (instancetype)_init;
- (void)_addTouch:(UITouch *)t forDelayedDelivery:(BOOL)delayed;
@end
@interface NSObject (ShackRemoteTouch)
+ (id)contextWithPoint:(CGPoint)p radius:(CGFloat)r event:(UIEvent *)e;   // _UIHitTestContext
@end
@interface UIView (ShackRemoteTouch)
- (UIResponder *)_hitTestWithContext:(id)context;
@end

static BOOL ready(void) {
    static BOOL ok;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        Class event = NSClassFromString(@"UITouchesEvent");
        ok = [event instancesRespondToSelector:@selector(_init)] && [event instancesRespondToSelector:@selector(_addTouch:forDelayedDelivery:)]
            && [NSClassFromString(@"_UIHitTestContext") respondsToSelector:@selector(contextWithPoint:radius:event:)]
            && [UIView instancesRespondToSelector:@selector(_hitTestWithContext:)];
        for (NSString *s in @[@"setWindow:", @"setView:", @"setPhase:", @"setTapCount:", @"setTimestamp:", @"_setLocationInWindow:resetPrevious:", @"_setIsFirstTouchForView:", @"_setPathIndex:", @"_setResponder:"])
            ok = ok && [UITouch instancesRespondToSelector:NSSelectorFromString(s)];
        if (!ok) NSLog(@"[MacShack] no remote touches on this iOS");
    });
    return ok;
}

static void send(UIWindow *window, int finger, int phase, CGPoint p) {
    static NSMutableDictionary<NSNumber *, NSArray *> *down;   // finger: its touch and its event, apart from those of the fingers on the device
    static NSTimeInterval lastUp;
    static CGPoint lastPlace;
    static NSUInteger taps;
    if (!down) down = [NSMutableDictionary new];
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    UITouch *t = down[@(finger)].firstObject;
    UIEvent *e = down[@(finger)].lastObject;
    if (phase == 0) {
        if (t) return;
        taps = now - lastUp < 0.35 && hypot(p.x - lastPlace.x, p.y - lastPlace.y) < 20 ? taps + 1 : 1;
        t = [UITouch new];
        e = [[NSClassFromString(@"UITouchesEvent") alloc] _init];
        t.window = window;
        t.tapCount = taps;
        [t _setPathIndex:20 + finger];
        [t _setLocationInWindow:p resetPrevious:YES];
        // SwiftUI's own gestures hang on a responder that is no view: asked as UIKit does, the point in the window's points.
        UIView *view = [window hitTest:p withEvent:e];
        UIResponder *r = [view _hitTestWithContext:[NSClassFromString(@"_UIHitTestContext") contextWithPoint:p radius:20 event:e]];
        if (r) [t _setResponder:r]; else t.view = view;
        [t _setIsFirstTouchForView:YES];
        static BOOL told;
        if (!told) { told = YES; NSLog(@"[MacShack] first touch on the other screen: %@ in %@, for %@", NSStringFromCGPoint(p), NSStringFromCGSize(window.bounds.size), (r ?: view).class); }
        down[@(finger)] = @[t, e];
    } else {
        if (!t) return;
        [t _setLocationInWindow:p resetPrevious:NO];
    }
    t.phase = phase == 0 ? UITouchPhaseBegan : phase == 1 ? UITouchPhaseMoved : UITouchPhaseEnded;
    t.timestamp = now;
    if (phase == 0) [e _addTouch:t forDelayedDelivery:NO];
    [UIApplication.sharedApplication sendEvent:e];
    if (phase == 2) {
        lastUp = now;
        lastPlace = p;
        [down removeObjectForKey:@(finger)];
    }
}

BOOL ShackRemoteTouch(UIWindow *window, int finger, int phase, CGPoint p) {
    if (!window || !ready()) return NO;
    dispatch_async(dispatch_get_main_queue(), ^{ send(window, finger, phase, p); });   // not inside the delivery of the device's own touch
    return YES;
}
