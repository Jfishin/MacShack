#import "PlayInput.h"
#import "MadeiraEngine.h"
#import "PlayDisplay.h"
#import "MacShackPlay-Swift.h"   // ScreenPointer
#import <GameController/GameController.h>

// Windows' MOUSEEVENTF_* (the engine's winios_pointer takes them raw).
enum { kMove = 0x0001, kAbsolute = 0x8000, kWheel = 0x0800, kHWheel = 0x1000 };
static const unsigned kDown[] = {0x0002, 0x0008, 0x0020}, kUp[] = {0x0004, 0x0010, 0x0040};   // left, right, middle

static __weak UIView *gView;
static BOOL gActive, gLocked, gEditing;    // gEditing: the layout editor is over the program
static NSMutableIndexSet *gKeys;      // virtual keys the program was told are down
static unsigned gButtons;             // bit 0 left, 1 right, 2 middle: as the program was told
static double gCarryX, gCarryY, gWheelX, gWheelY;

@implementation ShackPlayController
- (BOOL)prefersPointerLocked { return gLocked; }
// The whole screen, as a Mac game's window has it (PlayOverlay.swift, the AppKit shim's NSWindow.m): no status bar.
- (BOOL)prefersStatusBarHidden { return YES; }
- (BOOL)prefersHomeIndicatorAutoHidden { return YES; }
- (UIRectEdge)preferredScreenEdgesDeferringSystemGestures { return UIRectEdgeAll; }
@end

// Documents/Logs/play-input.txt: who has the pointer, a count of pointer events each second they happen, and the pads'
// buttons and stick directions as they change. Never which keys: what a player types (a password) stays out of files.
void ShackPlayInputNote(NSString *line) {
    static NSFileHandle *file;
    @synchronized (NSFileHandle.class) {   // PlaySwitches.m writes from its own queue
        if (!file) {
            NSString *path = [[NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES)[0] stringByAppendingPathComponent:@"Logs"]
                              stringByAppendingPathComponent:@"play-input.txt"];
            // Runs add to the file (a run's lines are found by its "input started"); it starts over past 256 KB.
            NSNumber *size = [NSFileManager.defaultManager attributesOfItemAtPath:path error:nil][NSFileSize];
            if (!size || size.unsignedLongLongValue > 256 << 10) [NSFileManager.defaultManager createFileAtPath:path contents:nil attributes:nil];
            file = [NSFileHandle fileHandleForWritingAtPath:path];
            [file seekToEndOfFile];
        }
        [file writeData:[[NSString stringWithFormat:@"%@ %@\n", NSDate.date, line] dataUsingEncoding:NSUTF8StringEncoding]];
    }
}

// A key or the mouse was used (YES), or a finger touched the picture (NO): MacShackPlay.m's on-screen controller
// leaves while the player is on keyboard and mouse.
NSNotificationName const ShackPlayHardwareInputChanged = @"ShackPlayHardwareInputChanged";
static BOOL gHardware;
BOOL ShackPlayHardwareInputInUse(void) { return gHardware; }
void ShackPlayHardwareInputUsed(BOOL used) {
    if (used == gHardware) return;
    gHardware = used;
    [NSNotificationCenter.defaultCenter postNotificationName:ShackPlayHardwareInputChanged object:nil];
}

static CGPoint gSpot = {0.5, 0.5};
// Pointer events by kind, noted once a second while there are any.
static unsigned gAbsolute, gRelative, gWheel;
static void countNote(void) {
    static CFAbsoluteTime last;
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (now - last < 1 || !(gAbsolute | gRelative | gWheel)) return;
    last = now;
    ShackPlayInputNote([NSString stringWithFormat:@"pointer: %u absolute moves, %u relative, %u wheel notches, at %.2f %.2f%@", gAbsolute, gRelative, gWheel, gSpot.x, gSpot.y, ScreenMouse.captured ? @" (captured)" : @""]);
    gAbsolute = gRelative = gWheel = 0;
}

static void setButtons(unsigned now) {
    if (now != gButtons) ShackPlayInputNote([NSString stringWithFormat:@"mouse buttons %u -> %u", gButtons, now]);
    for (int b = 0; b < 3; b++)
        if ((now ^ gButtons) & (1u << b)) MadeiraEnginePointer(0, 0, now & (1u << b) ? kDown[b] : kUp[b], 0);
    gButtons = now;
}

static void releaseAll(void) {
    if (gKeys.count) ShackPlayInputNote([NSString stringWithFormat:@"Play left the front: %lu keys released", (unsigned long)gKeys.count]);
    [gKeys enumerateIndexesUsingBlock:^(NSUInteger vk, BOOL *stop) { MadeiraEngineKey((int)vk, NO); }];
    [gKeys removeAllIndexes];
    setButtons(0);
}

// Where the pointer is in the program's picture, 0...1, and to the program. On a TV or monitor MacShack draws it, unless the program hides its own.
static BOOL gCursorShown = YES;   // as of the last tick
static void pointTo(CGPoint spot, CGSize screen) {
    gSpot = CGPointMake(fmin(fmax(spot.x, 0), 1), fmin(fmax(spot.y, 0), 1));
    CGPoint at = MadeiraEnginePoint(gSpot.x, gSpot.y, screen);
    MadeiraEnginePointer((int)at.x, (int)at.y, kMove | kAbsolute, 0);
    gAbsolute++; countNote();
}
static CGRect pictureOnDisplay(void) {   // empty without one
    CGSize b = PlayDisplayView().bounds.size, f = [[gView valueForKey:@"pictureRect"] CGRectValue].size;
    if (!b.width || !f.width || !f.height) return CGRectZero;
    CGFloat k = MIN(b.width / f.width, b.height / f.height);
    return CGRectMake((b.width - f.width * k) / 2, (b.height - f.height * k) / 2, f.width * k, f.height * k);
}
static void drawPointer(void) {
    CGRect r = pictureOnDisplay();
    if (!CGRectIsEmpty(r) && gCursorShown) [ScreenPointer moveTo:CGPointMake(r.origin.x + gSpot.x * r.size.width, r.origin.y + gSpot.y * r.size.height)];
}

// The pointer's place in the view as the program's screen position: its cursor goes exactly under the iPad's pointer.
static CGPoint gPointer;      // where the iPad's pointer was last seen over the view
static BOOL gPointerKnown;
static void moveTo(CGPoint p) {
    gPointer = p; gPointerKnown = YES;
    CGRect r = [[gView valueForKey:@"pictureRect"] CGRectValue];
    CGSize screen = MadeiraEngineScreen();
    if (CGRectIsEmpty(r) || !screen.width) return;
    pointTo(CGPointMake((p.x - r.origin.x) / r.size.width, (p.y - r.origin.y) / r.size.height), screen);
    drawPointer();
    static CGSize noted;
    if (!CGSizeEqualToSize(noted, screen)) { noted = screen; ShackPlayInputNote([NSString stringWithFormat:@"the program's screen is %dx%d, its picture %@", (int)screen.width, (int)screen.height, NSStringFromCGRect(r)]); }
}

// Scrolling in whole Windows wheel notches of 120; +y is away from the user, +x right.
static void scroll(double dx, double dy) {
    gWheelX += dx; gWheelY += dy;
    for (int n = 0; n < 32 && fabs(gWheelY) >= 1; n++) { int s = gWheelY > 0 ? 1 : -1; gWheelY -= s; MadeiraEnginePointer(0, 0, kWheel, (unsigned)(s * 120)); gWheel++; }
    for (int n = 0; n < 32 && fabs(gWheelX) >= 1; n++) { int s = gWheelX > 0 ? 1 : -1; gWheelX -= s; MadeiraEnginePointer(0, 0, kHWheel, (unsigned)(s * 120)); gWheel++; }
    countNote();
    if (fabs(gWheelX) >= 1) gWheelX = 0;   // a burst past 32 notches is dropped, not played back later
    if (fabs(gWheelY) >= 1) gWheelY = 0;
}

static void moveRaw(double dx, double dy) {   // +y is down
    gCarryX += dx; gCarryY += dy;
    int x = (int)gCarryX, y = (int)gCarryY;
    gCarryX -= x; gCarryY -= y;
    if (x || y) { MadeiraEnginePointer(x, y, kMove, 0); gRelative++; countNote(); }
}
void ShackPlayRemoteMove(double dx, double dy) {
    CGRect r = PlayDisplayView() ? pictureOnDisplay() : [[gView valueForKey:@"pictureRect"] CGRectValue];   // on the device: a layout's mouse pad
    CGSize screen = MadeiraEngineScreen();
    if (!gActive || CGRectIsEmpty(r) || !screen.width) return;
    if (!gCursorShown) { moveRaw(dx, dy); return; }   // camera look
    pointTo(CGPointMake(gSpot.x + dx / r.size.width, gSpot.y + dy / r.size.height), screen);
    drawPointer();
}
void ShackPlayRemoteButton(NSInteger button, BOOL down) {
    if (gActive || !down) setButtons(down ? gButtons | 1u << button : gButtons & ~(1u << button));
}
void ShackPlayRemoteScroll(double dx, double dy) { if (gActive) scroll(-dx / 60, dy / 60); }
void ShackPlayRemoteKey(NSInteger hidUsage, BOOL down) {
    int vk = ShackPlayVirtualKey(hidUsage);
    if (!vk || (down ? !gActive : ![gKeys containsIndex:vk])) return;
    down ? [gKeys addIndex:vk] : [gKeys removeIndex:vk];
    MadeiraEngineKey(vk, down);
}

static void attachKeyboard(GCKeyboard *keyboard) {
    keyboard.keyboardInput.keyChangedHandler = ^(GCKeyboardInput *input, GCControllerButtonInput *key, GCKeyCode code, BOOL pressed) {
        int vk = ShackPlayVirtualKey(code);
        // A key that went down while Play was not in front stays away from the program until it is released.
        if (!vk || (pressed ? !gActive : ![gKeys containsIndex:vk])) return;
        pressed ? [gKeys addIndex:vk] : [gKeys removeIndex:vk];
        MadeiraEngineKey(vk, pressed);
        ShackPlayHardwareInputUsed(YES);
    };
}

static unsigned mouseButtons(GCMouseInput *m) {
    return (m.leftButton.pressed ? 1 : 0) | (m.rightButton.pressed ? 2 : 0) | (m.middleButton.pressed ? 4 : 0);
}
static void attachMouse(GCMouse *mouse) {
    GCMouseInput *m = mouse.mouseInput;
    // Raw movement while the program hides its cursor (gLocked: the pointer is asked to be locked too, so the movement
    // keeps coming at the screen's edges); +y is up, Windows' is down.
    m.mouseMovedHandler = ^(GCMouseInput *input, float dx, float dy) {
        if (gActive) ShackPlayHardwareInputUsed(YES);
        if (!gActive) return;
        if (gLocked) moveRaw(dx, -dy); else [ScreenMouse movedX:dx y:-dy];   // on a TV or monitor: the arrow there
    };
    // Locked, UIKit's pointer touches are ignored (their place is where it hid the pointer): the buttons and the wheel come from here. Unlocked they come from the
    // game view's own events (ShackPlayInputPointerTouch, the scroll recogniser), which carry where the pointer is.
    GCControllerButtonValueChangedHandler button = ^(GCControllerButtonInput *b, float value, BOOL pressed) {
        if (gActive && (gLocked || ScreenMouse.captured)) setButtons(mouseButtons(m));
    };
    m.leftButton.pressedChangedHandler = button;
    m.rightButton.pressedChangedHandler = button;
    m.middleButton.pressedChangedHandler = button;
    m.scroll.valueChangedHandler = ^(GCControllerDirectionPad *pad, float first, float second) {
        if (ScreenMouse.captured) [ScreenMouse scrolledX:first y:second];
        if (gActive && (gLocked || ScreenMouse.captured)) scroll(second, -first);   // GCMouse: the wheel is the first value, negative away from the user
    };
}

// The player is told why the pointer stays: only the app switcher or a setting of iPadOS helps.
void ShackPlayInputLockRefused(UIView *over) {
    UILabel *note = [UILabel new];
    note.text = @"  Mouse look needs Full Screen Apps (Settings > Multitasking & Gestures). For now: the app switcher and back.  ";
    note.font = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
    note.textColor = UIColor.whiteColor;
    note.backgroundColor = [UIColor colorWithWhite:0 alpha:0.75];
    note.layer.cornerRadius = 10;
    note.clipsToBounds = YES;
    [note sizeToFit];
    note.center = CGPointMake(CGRectGetMidX(over.bounds), 60);
    [over addSubview:note];
    [UIView animateWithDuration:0.5 delay:8 options:0 animations:^{ note.alpha = 0; } completion:^(BOOL done) { [note removeFromSuperview]; }];
}

@interface ShackPlayPointer : NSObject
@end
@implementation ShackPlayPointer
- (void)hover:(UIHoverGestureRecognizer *)hover {
    // Only while the pointer is over the view: as a hover ends (the pointer locks, leaves) UIKit reports 0,0.
    if (!gActive || (hover.state != UIGestureRecognizerStateBegan && hover.state != UIGestureRecognizerStateChanged)) return;
    ShackPlayHardwareInputUsed(YES);
    if (!gLocked && !ScreenMouse.captured) moveTo([hover locationInView:gView]);
}
- (void)scroll:(UIPanGestureRecognizer *)pan {
    if (!gActive || gLocked || (ScreenMouse.captured && ScreenMouse.scrolls)) return;
    CGPoint t = [pan translationInView:gView];
    [pan setTranslation:CGPointZero inView:gView];
    scroll(-t.x / 40, t.y / 40);   // 40 points of scrolling to a notch; content follows the fingers
}
// Whether the program shows a cursor decides who has the pointer; asked a few times a second.
- (void)tick:(NSTimer *)timer {
    if (!gActive && !gEditing && UIApplication.sharedApplication.applicationState == UIApplicationStateActive) gActive = YES;   // became active before the observers were added
    BOOL shown = MadeiraEngineCursorShown();
    if (gCursorShown && !shown) [ScreenPointer hide];
    gCursorShown = shown;
    BOOL lock = gActive && GCMouse.mice.count && !shown;
    if (lock == gLocked) {
        // Asked for, not given 1 s later: with the iPad on Windowed Apps, iOS locks the pointer only after the app
        // switcher and back, and camera look stops at the screen's edge (Cavern of Dreams, Furi, Toree 3D, Queen's
        // Domain; 11-28). Nothing Play does gets it sooner (asking again, its controller or window again, a geometry
        // request; a scene activation is refused). Full Screen Apps locks at once. So the player is told, once a run.
        static unsigned waits;
        static BOOL told;
        if (!lock || gView.window.windowScene.pointerLockState.locked) { waits = 0; return; }
        if (told || ++waits < 4) return;
        told = YES;
        ShackPlayInputNote(@"pointer not locked 1 s after asking: the iPad is likely on Windowed Apps");
        ShackPlayInputLockRefused(gView);
        return;
    }
    gLocked = lock;
    setButtons(0);   // the other path owns the buttons from here
    gCarryX = gCarryY = 0;
    [gView.window.rootViewController setNeedsUpdateOfPrefersPointerLocked];
    // The program shows its cursor again: back to where the iPad's pointer is (camera look left Wine's anywhere).
    if (!lock && PlayDisplayView()) { pointTo(gSpot, MadeiraEngineScreen()); drawPointer(); }   // there: where the arrow was
    else if (!lock && gPointerKnown) moveTo(gPointer);

    ShackPlayInputNote([NSString stringWithFormat:@"the program %@ its cursor: pointer lock %@", lock ? @"hides" : @"shows", lock ? @"asked for" : @"given up"]);
}
- (void)lockChanged:(NSNotification *)n {   // what iOS did with the request: it locks only for a full-screen app in front
    UIPointerLockState *state = n.object;
    ShackPlayInputNote([NSString stringWithFormat:@"iOS says the pointer is %@ (asked: %@)", state.locked ? @"locked" : @"not locked", gLocked ? @"lock" : @"no lock"]);
}
- (void)active:(NSNotification *)n {
    gActive = [n.name isEqualToString:UIApplicationDidBecomeActiveNotification] && !gEditing;
    if (!gActive) releaseAll();
}
- (void)editing:(NSNotification *)n {
    gEditing = [n.object boolValue];
    gActive = !gEditing && UIApplication.sharedApplication.applicationState == UIApplicationStateActive;
    if (!gActive) releaseAll();
}
@end

void ShackPlayInputPointerTouch(UITouch *touch, UIEventButtonMask buttons) {
    if (!gActive || gLocked || ScreenMouse.captured) return;
    moveTo([touch locationInView:gView]);   // before the button: the click lands where the pointer is
    BOOL ended = touch.phase == UITouchPhaseEnded || touch.phase == UITouchPhaseCancelled;
    setButtons(ended ? 0 : ((buttons & UIEventButtonMaskPrimary ? 1 : 0) | (buttons & UIEventButtonMaskSecondary ? 2 : 0) |
                            (buttons & UIEventButtonMaskForButtonNumber(3) ? 4 : 0)));
}

void ShackPlayInputStart(UIView *view) {
    static ShackPlayPointer *pointer;
    if (pointer) return;
    pointer = [ShackPlayPointer new];
    gView = view;
    gKeys = [NSMutableIndexSet indexSet];
    gActive = UIApplication.sharedApplication.applicationState == UIApplicationStateActive;
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center addObserver:pointer selector:@selector(active:) name:UIApplicationDidBecomeActiveNotification object:nil];
    [center addObserver:pointer selector:@selector(active:) name:UIApplicationWillResignActiveNotification object:nil];
    [center addObserver:pointer selector:@selector(editing:) name:@"LayoutEditorShown" object:nil];
    [center addObserver:pointer selector:@selector(lockChanged:) name:UIPointerLockStateDidChangeNotification object:nil];
    ShackPlayInputNote([NSString stringWithFormat:@"input started: keyboard %@, %lu mouse or trackpad", GCKeyboard.coalescedKeyboard ? @"yes" : @"no", (unsigned long)GCMouse.mice.count]);
    [center addObserverForName:GCKeyboardDidConnectNotification object:nil queue:NSOperationQueue.mainQueue
                    usingBlock:^(NSNotification *n) { attachKeyboard(n.object); }];
    [center addObserverForName:GCMouseDidConnectNotification object:nil queue:NSOperationQueue.mainQueue
                    usingBlock:^(NSNotification *n) { attachMouse(n.object); }];
    if (GCKeyboard.coalescedKeyboard) attachKeyboard(GCKeyboard.coalescedKeyboard);
    for (GCMouse *mouse in GCMouse.mice) attachMouse(mouse);
    [view addGestureRecognizer:[[UIHoverGestureRecognizer alloc] initWithTarget:pointer action:@selector(hover:)]];
    UIPanGestureRecognizer *wheel = [[UIPanGestureRecognizer alloc] initWithTarget:pointer action:@selector(scroll:)];
    wheel.allowedScrollTypesMask = UIScrollTypeMaskAll;   // a wheel's steps and a trackpad's two fingers
    wheel.allowedTouchTypes = @[];                        // never a finger's drag: that is the program's touch
    [view addGestureRecognizer:wheel];
    [NSTimer scheduledTimerWithTimeInterval:0.25 target:pointer selector:@selector(tick:) userInfo:nil repeats:YES];
}
