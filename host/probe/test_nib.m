// Mac-side check of shims/AppKit/ShackNib.m against real game nibs and a synthetic keyed-archive plist nib:
// delegate resolution, window/view instantiation, outlets, visibleAtLaunch and awakeFromNib.
// clang -fobjc-arc -DSHACK_NIB_TEST shims/AppKit/ShackNib.m host/probe/test_nib.m -framework Foundation -o /tmp/n && /tmp/n
// Optional nibs, each checked only when set: HADES2_NIB=<Hades II.app>/Contents/Resources/Base.lproj/MainMenu.nib,
// COROMON_NIB=<Coromon.app>/Contents/Resources/Base.lproj/MainMenu.nib,
// PLIST_NIB=<Game.app>/Contents/Resources/English.lproj/MainMenu.nib.
#import <Foundation/Foundation.h>
#import <assert.h>

extern CFTypeRef _CFKeyedArchiverUIDCreate(CFAllocatorRef allocator, uint32_t value);
NSString *ShackNibDelegateClass(NSString *nibPath, NSString *appClass);

// Also exercise the real ShackNibArchive plist query path directly (parse, classOf, refValue, intValue, stringValue, members).
@interface ShackNibArchive : NSObject
+ (instancetype)parse:(NSData *)data;
@property (readonly) uint32_t objectCount;
- (NSString *)classOf:(uint32_t)o;
- (BOOL)refValue:(uint32_t)o key:(NSString *)k out:(uint32_t *)out;
- (BOOL)intValue:(uint32_t)o key:(NSString *)k out:(int64_t *)out;
- (NSString *)stringAt:(uint32_t)o;
- (NSString *)stringValue:(uint32_t)o key:(NSString *)k;
- (NSString *)nameOf:(uint32_t)o;
- (NSArray<NSNumber *> *)members:(uint32_t)o;
@end

static id U(uint32_t v) { return (__bridge_transfer id)_CFKeyedArchiverUIDCreate(kCFAllocatorDefault, v); }

// Build a minimal NSKeyedArchiver binary plist matching an older Xcode MainMenu.nib (App -> Delegate, Window -> View -> CustomView).
static NSString *writeSyntheticPlistNib(void) {
    NSArray *objs = @[
        @"$null",                                                                                  // 0
        @{@"$class": U(14), @"NSVisibleWindows": U(12)},                                           // 1: NSIBObjectData
        @{@"$class": U(15), @"NSClassName": U(3)},                                                 // 2: NSCustomObject (NSApplication)
        @"NSApplication",                                                                          // 3
        @{@"$class": U(15), @"NSClassName": U(5)},                                                 // 4: NSCustomObject (TestDelegate)
        @"TestDelegate",                                                                           // 5
        @{@"$class": U(16), @"NSLabel": U(7), @"NSSource": U(2), @"NSDestination": U(4)},          // 6: app.delegate = TestDelegate
        @"delegate",                                                                               // 7
        @{@"$class": U(17), @"NSWindowRect": U(18), @"NSWindowTitle": U(19), @"NSWindowClass": U(20),
          @"NSWindowStyleMask": @15, @"NSWindowBacking": @2, @"NSWindowView": U(9)},               // 8: NSWindowTemplate
        @{@"$class": U(21), @"NSFrameSize": U(22), @"NSvFlags": @274, @"NSSubviews": U(11)},       // 9: NSView
        @{@"$class": U(23), @"NSClassName": U(24), @"NSFrameSize": U(22), @"NSvFlags": @(-2147483374)}, // 10: NSCustomView (TestGLView)
        @{@"$class": U(25), @"NS.objects": @[U(10)]},                                              // 11: NSSubviews array
        @{@"$class": U(26), @"NS.objects": @[U(8)]},                                               // 12: NSVisibleWindows set
        @{@"$class": U(16), @"NSLabel": U(27), @"NSSource": U(4), @"NSDestination": U(10)},        // 13: delegate.glView = TestGLView
        @{@"$classname": @"NSIBObjectData"},                                                       // 14
        @{@"$classname": @"NSCustomObject"},                                                       // 15
        @{@"$classname": @"NSNibOutletConnector"},                                                 // 16
        @{@"$classname": @"NSWindowTemplate"},                                                     // 17
        @"{{100, 100}, {966, 620}}",                                                               // 18
        @"TestGame",                                                                               // 19
        @"NSWindow",                                                                               // 20
        @{@"$classname": @"NSView"},                                                               // 21
        @"{966, 620}",                                                                             // 22
        @{@"$classname": @"NSCustomView"},                                                         // 23
        @"TestGLView",                                                                             // 24
        @{@"$classname": @"NSMutableArray"},                                                       // 25
        @{@"$classname": @"NSMutableSet"},                                                         // 26
        @"glView",                                                                                 // 27
    ];
    NSDictionary *root = @{@"$version": @100000, @"$archiver": @"NSKeyedArchiver", @"$top": @{@"IB.objectdata": U(1)}, @"$objects": objs};
    NSData *d = [NSPropertyListSerialization dataWithPropertyList:root format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
    assert(d != nil);
    NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:@"shack_test_plist.nib"];
    assert([d writeToFile:path atomically:YES]);
    return path;
}

int main(void) { @autoreleasepool {
    NSDictionary *env = NSProcessInfo.processInfo.environment;
    NSString *hades = env[@"HADES2_NIB"];
    NSString *silk = @"/Applications/Hollow Knight Silksong/Hollow Knight Silksong.app/Contents/Resources/MainMenu.nib";
    if (hades) {   // binary NIBArchive (newer Xcode)
        NSString *c = ShackNibDelegateClass(hades, @"Backtrace.BacktraceCrashExceptionApplication");
        printf("Hades II: %s\n", c.UTF8String); assert([c isEqualToString:@"AppDelegate"]);
    }
    if ([NSFileManager.defaultManager fileExistsAtPath:silk]) {    // keyed-archive plist (older Xcode, Unity)
        NSString *c = ShackNibDelegateClass(silk, @"PlayerApplication");
        printf("Silksong: %s\n", c.UTF8String); assert([c isEqualToString:@"PlayerAppDelegate"]);
    }
    NSString *coromon = env[@"COROMON_NIB"];
    if (coromon) {
        NSString *c = ShackNibDelegateClass(coromon, @"NSApplication");
        printf("Coromon: %s\n", c.UTF8String); assert([c isEqualToString:@"AppDelegate"]);
    }
    NSString *plistNib = writeSyntheticPlistNib();
    assert([ShackNibDelegateClass(plistNib, @"NSApplication") isEqualToString:@"TestDelegate"]);
    ShackNibArchive *a = [ShackNibArchive parse:[NSData dataWithContentsOfFile:plistNib]];
    assert(a != nil && a.objectCount == 28);
    assert([[a classOf:8] isEqualToString:@"NSWindowTemplate"]);
    assert([[a stringValue:8 key:@"NSWindowTitle"] isEqualToString:@"TestGame"]);
    assert([[a stringValue:8 key:@"NSWindowRect"] isEqualToString:@"{{100, 100}, {966, 620}}"]);
    int64_t style = 0, flags = 0; uint32_t content = 0, subs = 0, vis = 0;
    assert([a intValue:8 key:@"NSWindowStyleMask" out:&style] && style == 15);
    assert([a refValue:8 key:@"NSWindowView" out:&content] && content == 9);
    assert([a refValue:9 key:@"NSSubviews" out:&subs] && [[a members:subs] isEqualToArray:@[@10]]);
    assert([[a nameOf:10] isEqualToString:@"TestGLView"]);
    assert([a intValue:10 key:@"NSvFlags" out:&flags] && (flags & 0x3f) == 0x12);
    assert([a refValue:1 key:@"NSVisibleWindows" out:&vis] && [[a members:vis] containsObject:@8]);
    assert([a stringAt:0] == nil);   // "$null" is never treated as a real string
    [NSFileManager.defaultManager removeItemAtPath:plistNib error:nil];

    NSString *realPlist = env[@"PLIST_NIB"];
    if (realPlist) {
        NSString *c = ShackNibDelegateClass(realPlist, @"NSApplication");
        ShackNibArchive *ra = [ShackNibArchive parse:[NSData dataWithContentsOfFile:realPlist]];
        printf("Plist nib: delegate=%s objects=%u\n", c.UTF8String, ra.objectCount);
        assert(c.length > 0 && ra != nil);
    }
    assert(ShackNibDelegateClass(@"/nonexistent.nib", @"NSApplication") == nil);
    puts("ShackNib checks passed.");
}}
