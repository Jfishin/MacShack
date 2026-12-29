// What opens Steam's menu besides the STEAM button (host/ShackGuide.m): two buttons or keys together, once both are let go.
#import "ShackGuide.h"
#import <GameController/GameController.h>
#import <objc/runtime.h>

@interface FakeKey : NSObject
@property (getter=isPressed) BOOL pressed;
@end
@implementation FakeKey
@end
@interface FakeKeyboard : NSObject
@property NSMutableDictionary<NSNumber *, FakeKey *> *keys;
@end
@implementation FakeKeyboard
- (id)keyboardInput { return self; }
- (id)buttonForKeyCode:(GCKeyCode)code { return self.keys[@(code)] ?: (self.keys[@(code)] = [FakeKey new]); }
@end
@interface ShackTouchPadController : NSObject   // the on-screen pad's class name
@property GCExtendedGamepad *extendedGamepad;
@end
@implementation ShackTouchPadController
@end

static NSArray *pads;
static FakeKeyboard *keyboard;
static NSMutableArray<NSString *> *got;
static int failed;

static void polls(void) { [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.08]]; }
static void check(NSString *what, NSArray *want) {
    polls();
    BOOL ok = [got isEqual:want];
    printf("%s %s%s\n", ok ? "ok  " : "FAIL", what.UTF8String, ok ? "" : [NSString stringWithFormat:@": %@", got].UTF8String);
    failed += !ok;
    [got removeAllObjects];
}
static void set(GCControllerButtonInput *b, BOOL down) { [b setValue:down]; }
static void key(GCKeyCode code, BOOL down) { ((FakeKey *)[keyboard buttonForKeyCode:code]).pressed = down; }

int main(void) { @autoreleasepool {
    got = [NSMutableArray array];
    keyboard = [FakeKeyboard new]; keyboard.keys = [NSMutableDictionary dictionary];
    method_setImplementation(class_getClassMethod(GCController.class, @selector(controllers)), imp_implementationWithBlock(^(id c) { return pads; }));
    method_setImplementation(class_getClassMethod(GCKeyboard.class, @selector(coalescedKeyboard)), imp_implementationWithBlock(^(id c) { return keyboard; }));
    GCController *one = [GCController controllerWithExtendedGamepad], *two = [GCController controllerWithExtendedGamepad];
    ShackTouchPadController *screen = [ShackTouchPadController new];
    screen.extendedGamepad = [GCController controllerWithExtendedGamepad].extendedGamepad;
    pads = @[one, two, screen];
    GCExtendedGamepad *a = one.extendedGamepad, *b = two.extendedGamepad, *s = screen.extendedGamepad;
    if (!a.buttonOptions || !a.buttonMenu) { puts("FAIL no View button on the test's pad"); return 1; }
    void (^watch)(NSString *) = ^(NSString *what) { [got addObject:what]; };
    ShackGuideWatch(watch);

    set(a.buttonMenu, YES); check(@"Menu alone", @[]);
    set(a.buttonOptions, YES); check(@"View and Menu held: not yet", @[]);
    set(a.buttonMenu, NO); check(@"one let go: not yet", @[]);
    set(a.buttonOptions, NO); check(@"both let go", @[@"View+Menu"]);
    check(@"and only once", @[]);
    set(a.buttonOptions, YES); polls(); set(a.buttonOptions, NO); check(@"View alone", @[]);
    set(a.buttonOptions, YES); set(b.buttonMenu, YES); polls(); set(a.buttonOptions, NO); set(b.buttonMenu, NO); check(@"one button each on two players' pads", @[]);
    set(b.buttonOptions, YES); set(b.buttonMenu, YES); polls(); set(b.buttonOptions, NO); set(b.buttonMenu, NO); check(@"the second player's pad", @[@"View+Menu"]);
    set(s.buttonOptions, YES); set(s.buttonMenu, YES); polls(); set(s.buttonOptions, NO); set(s.buttonMenu, NO); check(@"not the on-screen pad", @[]);

    key(GCKeyCodeTab, YES); polls(); key(GCKeyCodeTab, NO); check(@"Tab alone", @[]);
    for (NSNumber *shift in @[@(GCKeyCodeLeftShift), @(GCKeyCodeRightShift)]) {
        key(shift.longValue, YES); polls(); key(GCKeyCodeTab, YES); polls(); key(GCKeyCodeTab, NO); check(@"Shift still held: not yet", @[]);
        key(shift.longValue, NO); check(@"Shift+Tab", @[@"Shift+Tab"]);
    }

    key(GCKeyCodeLeftShift, YES); key(GCKeyCodeTab, YES); polls();
    ShackGuideWatch(nil); key(GCKeyCodeLeftShift, NO); key(GCKeyCodeTab, NO); check(@"nobody listens", @[]);
    ShackGuideWatch(watch); check(@"nothing left over from before", @[]);
    pads = @[]; keyboard = nil; check(@"no pad and no keyboard", @[]);
    puts(failed ? "FAILED" : "all ok");
    return failed != 0;
} }
