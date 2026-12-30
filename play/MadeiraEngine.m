#import "MadeiraEngine.h"
#import "PlayDisplay.h"
#import "PlayD3DMetal.h"
#import "PlayOptions.h"
#import "PlaySetup.h"
#import "PlaySound.h"
#import <Metal/Metal.h>
#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <mach/mach.h>
#import <mach-o/dyld.h>
#import <os/proc.h>
#import <os/lock.h>
#import <stdatomic.h>
#import "ShackJIT.h"
#import "EngineBundle.h"
#import "ShackPlay.h"
#import "vendor/fishhook.h"

// Runs Madeira's Windows engine (Windows/engine in the App Group, laid out by MacShack's Set up Windows games: the
// release's app executable made a library, MadeiraEngine.dylib, GPL-3.0) in MacShack Play the way Madeira's own app does
// from its "x64 DX11 cube" button (its ContentView runWineFullSequence), minus the SwiftUI: JIT pool, wineserver, the
// Windows program, drawing into Play's own CAMetalLayer (madeira_display_set_layer). Calls go through dlsym: the engine
// stays a separate library.

// Madeira's pool rules (its StikJITHelper.allocatePool): RX at or above 0x119000000 (FEX's dispatcher emit is
// position-dependent below it) and outside the guest window [0x70, 0x80) GB. The debugger picks the RX address
// (only its own allocations become executable), so: pin low address space up to 0x119000000, and hold the whole
// guest band while it picks, so RX can only land in the hole above our images (~1.3 GB before the engine loads), or
// fail.
// That hole ends at the shared cache (0x180000000), and whatever Play maps before the engine starts can split it: on the
// iPad, 1 in ~5 launches had no 896 MB piece left (the script's "RX allocation failed: E53"). So main() holds the space
// (1.2 GB if it can: slack against maps made while the debugger attaches, and the 587 MB from 0x140000000 that Onimusha: Way of the
// Sword needs) and preparePool gives it back just before
// the debugger picks RX, first fit, from the lowest free hole.
// malloc's first regions can land inside the hole before main (iPhone, Hi-Fi Rush: 8 MB at 0x143d00000, two 685 MB
// pieces left), so the hold takes the largest piece down to 544 MB, and a pool asked for more than was held gets that less
// 32 MB of slack. It was 640 MB less 128 until MOTORSLICE Demo, which needs 601 MB, got 512: its DLLs then failed with
// STATUS_NO_MEMORY and it ended with "DLL not found" (iPad, 12-26). With less than 928 MB held Play is started once more.
// A Windows .exe without relocations (GameMaker's x64 runner: Advent NEON) loads only at its link base, 0x140000000,
// in that hole: Madeira runs every Windows process in Play's address space. The hole ends below the main thread's stack
// (~0x16b000000), so no 896 MB piece lies beside that address: such a game gets a 512 MB pool, and Play holds its image
// range from before the pool is picked until the engine maps the game there (imageMap): the engine's libraries, which
// dyld puts in the lowest gap above the pool, and macshack-launch.exe and steam.exe, which link there too, go elsewhere.
// 512 MB ran out in Onimusha: Way of the Sword (iPad, 2026-12-28: "JIT pool exhausted", closed after its first frame). A big one
// gets all that is free below it (592 MB as a rule), and its plain x64 DLLs run from where they are loaded, as its .exe does,
// instead of from copies in the pool (MADEIRA_X64_IMAGE_NOCOPY, Madeira's own advice for such games).
// ponytail: only the piece below 0x140000000; one that outgrows it too needs Madeira's split pool.
static BOOL FixedImageRange(NSString *path, vm_address_t *base, vm_size_t *size) {
    NSData *d = path ? [NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:NULL] : nil;
    const uint8_t *b = d.bytes;
    if (d.length < 0x40 || b[0] != 'M' || b[1] != 'Z') return NO;
    uint32_t pe = OSReadLittleInt32(b, 0x3c);
    if ((NSUInteger)pe + 84 > d.length || memcmp(b + pe, "PE\0\0", 4) || OSReadLittleInt16(b, pe + 24) != 0x20b) return NO;   // PE32+
    if (!(OSReadLittleInt16(b, pe + 22) & 1)) return NO;   // IMAGE_FILE_RELOCS_STRIPPED
    *base = OSReadLittleInt64(b, pe + 48); *size = OSReadLittleInt32(b, pe + 80);
    return *base < 0x180000000 && *base + *size > 0x119000000;
}

// The engine maps an image at its link base with anon_mmap_tryfixed: mach_vm_map, VM_FLAGS_FIXED there, the image's
// size. Called so for the held range, the hold goes first; anything else asking for it (steam.exe at its own size,
// a VirtualAlloc there) finds it taken and goes elsewhere.
static mach_vm_address_t gImageHeld;
static mach_vm_size_t gImageSize;

// The space just below 0x180000000, held for the engine's libraries. A 64-bit Windows DLL links at 0x180000000 by
// default (steam_api64.dll, xinput1_4.dll), where iOS's shared cache is, so the engine puts each just below it, the same
// way (tryfixed), when the game loads it. That space is also the lowest free memory in Play, where iOS puts everything
// new: by the time Outer Wilds loaded steam_api64.dll, DXMT's 32 MB Metal buffers had filled it ("[holes<64G] free=1
// MB"), the engine found no place at all ("[va-scan] FAILED", STATUS_NO_MEMORY), the game had no Steam API and drew
// nothing (iPad, 11-14: every start from Big Picture, half of the starts from a Mac). Held from launch, the space is
// out of iOS's reach, and a piece goes back the moment the engine asks to map exactly there (imageMap), page by page:
// a page already given is the engine's own mapping and is left alone.
enum { kLowPage = 0x4000, kLowMax = 128 << 20 };
static mach_vm_address_t gLowHeld;
static mach_vm_size_t gLowSize;
static uint8_t gLowGiven[kLowMax / kLowPage];
static os_unfair_lock gLowLock = OS_UNFAIR_LOCK_INIT;
static _Atomic unsigned gLowPieces;
static void giveLow(mach_vm_address_t address, mach_vm_size_t size) {
    mach_vm_address_t from = address & ~(mach_vm_address_t)(kLowPage - 1), to = (address + size + kLowPage - 1) & ~(mach_vm_address_t)(kLowPage - 1);
    if (!gLowHeld || from < gLowHeld || to > gLowHeld + gLowSize || from >= to) return;
    os_unfair_lock_lock(&gLowLock);
    BOOL whole = YES;
    for (mach_vm_address_t a = from; a < to; a += kLowPage) whole &= !gLowGiven[(a - gLowHeld) / kLowPage];
    if (whole) {
        for (mach_vm_address_t a = from; a < to; a += kLowPage) gLowGiven[(a - gLowHeld) / kLowPage] = 1;
        vm_deallocate(mach_task_self(), from, to - from);
        gLowPieces++;
    }
    os_unfair_lock_unlock(&gLowLock);
}
static kern_return_t (*gMachVmMap)(vm_map_t, mach_vm_address_t *, mach_vm_size_t, mach_vm_offset_t, int, mem_entry_name_port_t,
                                   memory_object_offset_t, boolean_t, vm_prot_t, vm_prot_t, vm_inherit_t);
static kern_return_t imageMap(vm_map_t task, mach_vm_address_t *address, mach_vm_size_t size, mach_vm_offset_t mask, int flags,
                              mem_entry_name_port_t object, memory_object_offset_t offset, boolean_t copy, vm_prot_t cur,
                              vm_prot_t max, vm_inherit_t inheritance) {
    mach_vm_address_t held = gImageHeld;
    if (held && *address == held && !(flags & VM_FLAGS_ANYWHERE) && size >= gImageSize && size < gImageSize + (1u << 20) &&
        __sync_bool_compare_and_swap(&gImageHeld, held, 0))
        vm_deallocate(mach_task_self(), held, gImageSize);
    if (gLowHeld && !(flags & VM_FLAGS_ANYWHERE)) giveLow(*address, size);
    return gMachVmMap(task, address, size, mask, flags, object, offset, copy, cur, max, inheritance);
}

uint64_t PlayAddressesLeft(void) {
    task_vm_info_data_t vi = {0};
    mach_msg_type_number_t n = TASK_VM_INFO_COUNT;
    task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&vi, &n);
    return vi.max_address - vi.min_address - vi.virtual_size;
}

// One of the engine's imports pointed at Play's function instead (fishhook wants the image's slide).
static void rebindInEngine(const void *engineSymbol, struct rebinding rebinding) {
    Dl_info info;
    for (uint32_t i = 0; dladdr(engineSymbol, &info) && i < _dyld_image_count(); i++)
        if ((const void *)_dyld_get_image_header(i) == info.dli_fbase) {
            rebind_symbols_image((void *)info.dli_fbase, _dyld_get_image_vmaddr_slide(i), &rebinding, 1);
            return;
        }
}

// The engine sets WINEDEBUG itself before starting Wine (its default, or MADEIRA_DEBUG_VERBOSE's set), over the game's
// launch options: a WINEDEBUG there (+seh, for the address of an exception) is kept.
static char *gWineDebug;
static int (*gSetenv)(const char *, const char *, int);
static int engineSetenv(const char *name, const char *value, int overwrite) {
    return gSetenv(name, gWineDebug && !strcmp(name, "WINEDEBUG") ? gWineDebug : value, overwrite);
}

static NSString *releaseImageOnItsMap(const void *engineSymbol) {
    if (gImageHeld || gLowHeld) rebindInEngine(engineSymbol, (struct rebinding){"mach_vm_map", (void *)imageMap, (void **)&gMachVmMap});
    NSString *low = gLowHeld ? [NSString stringWithFormat:@"%llu MB below 0x180000000 held for the engine's libraries", gLowSize >> 20] : @"nothing held below 0x180000000";
    if (gMachVmMap) return gImageHeld ? [@"the game's image range stays held until the engine maps the game there; " stringByAppendingString:low] : low;
    if (gImageHeld) vm_deallocate(mach_task_self(), gImageHeld, gImageSize);
    if (gLowHeld) vm_deallocate(mach_task_self(), gLowHeld, gLowSize);
    gImageHeld = 0; gLowHeld = 0;
    return @"the engine has no mach_vm_map import: the held ranges are given back now";
}

static vm_address_t gHeld;
static vm_size_t gHeldSize;
static char gInTheWay[600];   // what was in the hole at launch, when less than 1 GB could be held

// What is mapped between two addresses: address, size, tag, the image it belongs to.
static void listMaps(vm_address_t a, vm_address_t end, char *to, size_t room) {
    vm_size_t size;
    natural_t depth = 0;
    vm_region_submap_info_data_64_t info;
    mach_msg_type_number_t count = VM_REGION_SUBMAP_INFO_COUNT_64;
    size_t used = 0;
    while (used < room - 80 && a < end &&
           vm_region_recurse_64(mach_task_self(), &a, &size, &depth, (vm_region_recurse_info_t)&info, &count) == KERN_SUCCESS && a < end) {
        Dl_info image = { 0 };
        dladdr((const void *)a, &image);
        const char *name = image.dli_fname ? strrchr(image.dli_fname, '/') : NULL;
        used += snprintf(to + used, room - used, " 0x%lx+%lu MB tag %u%s%s;", (unsigned long)a,
                         (unsigned long)(size >> 20), info.user_tag, name ? " " : "", name ? name + 1 : "");
        a += size;
        count = VM_REGION_SUBMAP_INFO_COUNT_64;
    }
}

void MadeiraEngineHoldPoolSpace(void) {
    for (vm_size_t size = 1232u << 20; size >= (544u << 20) && !gHeld; size -= 16u << 20)
        for (vm_address_t a = 0x119000000; a + size <= 0x180000000; a += 16u << 20) {
            vm_address_t at = a;   // FIXED: fails, never moves or replaces, where something already is
            if (vm_allocate(mach_task_self(), &at, size, VM_FLAGS_FIXED) == KERN_SUCCESS) { gHeld = at; gHeldSize = size; break; }
        }
    // The libraries' space (above), after the pool's so the pool has first pick: the top of the hole, as much as is free.
    for (vm_size_t size = kLowMax; size >= (16u << 20) && !gLowHeld; size >>= 1) {
        vm_address_t at = 0x180000000 - size;
        if (vm_allocate(mach_task_self(), &at, size, VM_FLAGS_FIXED) == KERN_SUCCESS) { gLowHeld = at; gLowSize = size; }
    }
    // A fence page just below, kept for good (already taken is fine too): a free gap there, under the pins' 16 MB, would
    // join the space when it is given back, and RX would start below 0x119000000 (seen on the iPad: rx 0x1180e0000).
    vm_address_t fence = gHeld - vm_page_size;
    if (gHeld) vm_allocate(mach_task_self(), &fence, vm_page_size, VM_FLAGS_FIXED);
    if (gHeldSize < (1024u << 20)) listMaps(0x119000000, 0x180000000, gInTheWay, sizeof gInTheWay);   // for preparePool's report
}

static BOOL isFree(vm_address_t from, vm_address_t to) {
    vm_address_t at = from;
    if (from >= to) return YES;
    if (vm_allocate(mach_task_self(), &at, to - from, VM_FLAGS_FIXED) != KERN_SUCCESS) return NO;
    vm_deallocate(mach_task_self(), at, to - from);
    return YES;
}

// iOS puts malloc's first regions at another place in this space each time. An ordinary program runs in less than it asks for. One
// fixed at its link base does not start at all without its range: Onimusha: Way of the Sword's was free in two of six starts (iPad, 12-28).
int MadeiraEngineStartsAgain(NSString *exe) {
    vm_address_t image; vm_size_t size;
    return FixedImageRange(exe, &image, &size) ? 6 : 1;
}

NSString *MadeiraEnginePoolSpaceIsShort(NSString *exe) {
    vm_address_t image; vm_size_t size;
    NSString *held = [NSString stringWithFormat:@"held %lu MB at 0x%lx", (unsigned long)(gHeldSize >> 20), (unsigned long)gHeld];
    if (!FixedImageRange(exe, &image, &size)) return ShackPlayPoolIsShort(gHeldSize >> 20) ? held : nil;
    // Its own range: what is outside the held space must be free too.
    vm_address_t end = image + size, heldEnd = gHeld + gHeldSize;
    if (ShackPlayPoolFitsBeside(gHeld, gHeldSize, image, size) && isFree(image, MIN(end, gHeld)) && isFree(MAX(image, heldEnd), end)) return nil;
    char maps[600] = "";
    if (heldEnd < end) listMaps(MAX(image, heldEnd), end, maps, sizeof maps);
    return [held stringByAppendingFormat:@"; the program needs 0x%lx+0x%lx; above what is held:%s", (unsigned long)image, (unsigned long)size, maps];
}

void MadeiraEngineReleasePoolSpace(void) {   // the fence page stays: it is one page
    if (gHeld) vm_deallocate(mach_task_self(), gHeld, gHeldSize);
    if (gLowHeld) vm_deallocate(mach_task_self(), gLowHeld, gLowSize);   // a Mac game: no engine will ask for it
    gHeld = 0; gLowHeld = 0;
}

static NSString *preparePool(size_t mb, vm_address_t image, vm_size_t imageSize) {
    for (int i = 0; i < 32; i++) {   // kept for the process's life, as Madeira does
        vm_address_t a = 0;
        if (vm_allocate(mach_task_self(), &a, 16u << 20, VM_FLAGS_ANYWHERE) != KERN_SUCCESS) break;
        // No room left below: this one lies past the held space, in the way of a big fixed-base image (Onimusha: at 0x159000000).
        if (a >= 0x119000000) vm_deallocate(mach_task_self(), a, 16u << 20);
        if (a + (16u << 20) >= 0x119000000) break;
    }
    NSString *held = gHeld ? [NSString stringWithFormat:@"held %lu MB at 0x%lx from launch%s%s", (unsigned long)(gHeldSize >> 20), (unsigned long)gHeld, gInTheWay[0] ? "; in the way:" : "", gInTheWay]
                           : [NSString stringWithFormat:@"nothing held from launch: no 544 MB hole then; in the way:%s", gInTheWay];
    mb = ShackPlayPoolMB(mb, gHeldSize >> 20);
    if (gHeld) vm_deallocate(mach_task_self(), gHeld, gHeldSize);
    gHeld = 0;
    vm_address_t at = image;   // a fixed-base .exe's range: held from here until the engine maps the game (imageMap)
    if (imageSize && vm_allocate(mach_task_self(), &at, imageSize, VM_FLAGS_FIXED) == KERN_SUCCESS) { gImageHeld = image; gImageSize = imageSize; }
    if (imageSize) held = [held stringByAppendingFormat:@"; the game's fixed-base image 0x%lx+0x%lx %@", (unsigned long)image,
                           (unsigned long)imageSize, gImageHeld ? @"held" : @"was already taken"];
    // The guest band is held only while the debugger picks RX: the RW alias may then land at 0x7000000000, where
    // Madeira's engine expects it (its usable-VA floor is 0x7000000000 + pool size).
    if (!ShackJITPoolSetupAvoiding(mb << 20, 0x7000000000, 0x1000000000))
        return [NSString stringWithFormat:@"no JIT pool (debugger not attached, or no %zu MB hole above 0x119000000; %@)", mb, held];
    unsigned long long rx = 0, rw = 0, size = 0;
    sscanf(getenv("SHACK_JIT_POOL") ?: "", "%llx,%llx,%llx", &rx, &rw, &size);
    if (rx < 0x119000000 || (rx + size > 0x7000000000 && rx < 0x8000000000))
        return [NSString stringWithFormat:@"bad pool placement rx 0x%llx (%@)", rx, held];
    char v[32];
    snprintf(v, sizeof v, "%llx", rx); setenv("WINE_IOS_JIT_RX", v, 1);   // hex, no 0x (Madeira's format)
    snprintf(v, sizeof v, "%llx", rw); setenv("WINE_IOS_JIT_RW", v, 1);
    snprintf(v, sizeof v, "%llx", size); setenv("WINE_IOS_JIT_SIZE", v, 1);
    setenv("MADEIRA_DETACHED", "1", 1);
    return [NSString stringWithFormat:@"pool rx 0x%llx rw 0x%llx %llu MB (%@)", rx, rw, size >> 20, held];
}

// Input: the engine's own entry points (Madeira's app calls them from its game view and GamepadInput).
static void (*g_touch[3])(int, int);
static void (*g_padSet)(int, const ShackPadState *);
static _Atomic uint64_t g_touches, g_pads;

// The program's screen as it is now: a game that changes the display mode changes it (Megabonk ran 1112x648 on a
// 1112x832 screen: positions scaled to the size it was started with landed 28% too low, and its menu followed them down).
static void (*g_screenSize)(int *, int *);
CGSize MadeiraEngineScreen(void) {
    int w = 0, h = 0;
    if (g_screenSize) g_screenSize(&w, &h);
    if (w > 0 && h > 0) return CGSizeMake(w, h);
    const char *ew = getenv("MADEIRA_SCREEN_W"), *eh = getenv("MADEIRA_SCREEN_H");
    return ew && eh ? CGSizeMake(atoi(ew), atoi(eh)) : CGSizeZero;
}

// Plain Windows windows (a message box, a launcher, a game without 3D): the engine draws them in a view of Play's, the whole
// Windows screen fitted into it, whatever the 3D picture's scaling.
static UIView *g_plainWindows;   // that view (main queue); nil: they are not asked for
static void (*g_plainWindowsHost)(void *, int);
static int (*g_gameClientRect)(int *, int *, int *, int *);
static int (*g_listWindows)(struct PlayWindow *, int);
static int (*g_swapchainOf)(void *);
static void *(*g_swapchainAt)(int);
static void (*g_tellGameWindow)(void *);
BOOL MadeiraEngineShowsPlainWindows(void) { return g_plainWindows && !g_gameClientRect(NULL, NULL, NULL, NULL); }

@interface ShackPlainWindows : UIView
@end
@implementation ShackPlainWindows
- (void)layoutSubviews {   // the engine fits them into this view's size only when told
    [super layoutSubviews];
    g_plainWindowsHost((__bridge void *)self, 1);
}
@end

NSNotificationName const MadeiraEngineScreenChanged = @"MadeiraEngineScreenChanged";
NSNotificationName const MadeiraEngineFirstPicture = @"MadeiraEngineFirstPicture";
static _Atomic BOOL g_noPicture, g_black;
BOOL MadeiraEngineHasNoPicture(void) { return g_noPicture; }
BOOL MadeiraEngineStaysBlack(void) { return g_black; }

// Main queue, four times a second: finds the window that has the 3D picture and takes a launcher off it (PlaySetup.h).
static void lookAtPlainWindows(BOOL drew, CGSize picture) {
    static struct PlayWindows known;
    static CFAbsoluteTime shown;   // the last time no window was black, or one with a picture
    unsigned long long game = known.game;
    BOOL away = known.away;
    struct PlayWindow windows[64];
    int count = g_listWindows(windows, 64);
    for (int i = 0; i < count; i++) windows[i].metal = g_swapchainOf((void *)windows[i].hwnd) != 0;   // the list says so in desktop sessions only
    BOOL swapchain = NO;
    for (int i = 0; i < 32; i++) swapchain |= g_swapchainAt(i) != NULL;   // its whole table
    unsigned long long unknown = PlayLookAtWindows(&known, windows, count, swapchain, drew, picture, CFAbsoluteTimeGetCurrent());
    if (unknown) g_tellGameWindow((void *)unknown);   // every time: a new swapchain in a child window makes the engine forget it
    // The engine never draws a window again that it was told about, and a launcher is needed once the game is over: so
    // the engine's view of them only scrolls to where there are none. The engine then says where the game's window is.
    UIView *drawn = g_plainWindows.subviews.firstObject;   // made anew at times
    CGRect bounds = drawn.bounds;
    bounds.origin.y = known.away ? 100000 : 0;
    drawn.bounds = bounds;
    if (known.game != game || known.away != away)   // into the engine's log
        fprintf(stderr, "[macshack] the game's window: 0x%llx, plain windows %s\n", known.game, known.away ? "put away" : "shown");
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (!PlayUnshownWindow(&known, windows, count, MadeiraEngineScreen()) || !shown || !known.flat) shown = now;   // it keeps count: at every look
    BOOL black = now - shown > 20;   // Direct3D 9 to 12 and Vulkan have a swapchain by then; OpenGL, older Direct3D's way here, says nothing before its first frame
    if (known.flat == g_noPicture && black == g_black) return;
    g_noPicture = known.flat;
    g_black = black;
    [NSNotificationCenter.defaultCenter postNotificationName:MadeiraEngineScreenChanged object:nil];
}

CGPoint MadeiraEnginePoint(double x, double y, CGSize screen) {
    CGRect shown = {CGPointZero, screen};
    int left, top, width, height;
    if (g_plainWindows && g_gameClientRect(&left, &top, &width, &height)) shown = CGRectMake(left, top, width, height);
    return PlayScreenPoint(x, y, shown, screen);
}

void MadeiraEngineTouch(NSInteger phase, double x, double y) {
    if (phase < 0 || phase > 2 || !g_touch[phase]) return;
    CGSize screen = MadeiraEngineScreen();   // game coordinates, as Madeira's mapTouch
    CGPoint p = MadeiraEnginePoint(x, y, CGSizeMake(screen.width ?: 960, screen.height ?: 540));
    g_touch[phase]((int)p.x, (int)p.y);
    g_touches++;
}

static void (*g_key)(int, int), (*g_pointer)(int, int, unsigned, unsigned);
// Madeira's WiniosCursor.h: what the program's cursor is doing, reported once the app asks (winios_direct_cursor_enable).
struct CursorState { int x, y, shown, w, h, hot_x, hot_y; unsigned image_serial, reports; };
static void (*g_cursorGet)(struct CursorState *);
static _Atomic uint64_t g_keys, g_pointers;
static void cursorChanged(void) {}   // the engine's notice of a change: Play asks when it needs to know

void MadeiraEngineKey(int vk, BOOL down) {
    if (!g_key) return;
    g_key(vk, down);
    g_keys++;
}
void MadeiraEnginePointer(int x, int y, unsigned flags, unsigned data) {
    if (!g_pointer) return;
    g_pointer(x, y, flags, data);
    g_pointers++;
}
BOOL MadeiraEngineCursorShown(void) {
    if (!g_cursorGet) return YES;
    struct CursorState state = {0};
    g_cursorGet(&state);
    return !state.reports || state.shown;
}
BOOL MadeiraEnginePad(NSInteger index, const ShackPadState *state) {
    static uint32_t packets[4];
    if (index < 0 || index > 3 || !g_padSet) return NO;
    if (!state) { g_padSet((int)index, NULL); g_pads++; return YES; }   // disconnected
    ShackPadState s = *state;
    s.packet = ++packets[index];   // Play sends only changes
    g_padSet((int)index, &s);
    g_pads++;
    return YES;
}

static NSString *logTail(NSString *path, NSUInteger bytes) {   // the end of the file only: the engine's log runs to megabytes a minute
    NSFileHandle *file = [NSFileHandle fileHandleForReadingAtPath:path];
    if (!file) return @"(no log)";
    unsigned long long size = [file seekToEndOfFile];
    [file seekToFileOffset:size > bytes ? size - bytes : 0];
    NSData *d = [file readDataToEndOfFile];
    return [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] ?: [[NSString alloc] initWithData:d encoding:NSISOLatin1StringEncoding];
}

// The engine appends to Documents/madeira-log.txt and Madeira's own app starts a new one at each launch, keeping the
// last as madeira-log.prev.txt. Play does the same per run once the log is large: it had reached 137 MB (iPad, 11-14).
static void rotateEngineLog(NSString *docs) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *log = [docs stringByAppendingPathComponent:@"madeira-log.txt"], *prev = [docs stringByAppendingPathComponent:@"madeira-log.prev.txt"];
    if ([[fm attributesOfItemAtPath:log error:nil] fileSize] < (16 << 20)) return;
    [fm removeItemAtPath:prev error:nil];
    [fm moveItemAtPath:log toPath:prev error:nil];
}

// A Steam game folder seen where Steam games live in a prefix (and where Madeira's own library puts them):
// C:\Program Files (x86)\Steam\steamapps\common\<game> is a link to the folder (in the App Group's Steam library).
static NSString *linkGame(NSString *prefix, NSString *game, NSString *folder) {
    NSString *common = [prefix stringByAppendingPathComponent:@"drive_c/Program Files (x86)/Steam/steamapps/common"];
    NSString *link = [common stringByAppendingPathComponent:game];
    [NSFileManager.defaultManager createDirectoryAtPath:common withIntermediateDirectories:YES attributes:nil error:nil];
    unlink(link.fileSystemRepresentation);   // an earlier run's link (never a real folder: rmdir would be needed)
    if (symlink(folder.fileSystemRepresentation, link.fileSystemRepresentation)) return [NSString stringWithFormat:@"link failed: %s", strerror(errno)];
    return [NSString stringWithFormat:@"linked %@ -> %@", game, folder];
}

NSString *MadeiraEngineDirectory(void) {
    NSString *macshack = ShackPlayMacShackID(NSBundle.mainBundle.bundleIdentifier);
    NSURL *group = [NSFileManager.defaultManager containerURLForSecurityApplicationGroupIdentifier:ShackPlayGroup(macshack)];
    // MACSHACK_ENGINE=d3dm (Play sets it from the launch's "engine"): the D3DMetal engine, Windows/engine-d3dm.
    const char *variant = getenv("MACSHACK_ENGINE");
    NSString *name = variant && !strcmp(variant, "d3dm") ? @"Windows/engine-d3dm" : @"Windows/engine";
    return group ? [group.path stringByAppendingPathComponent:name] : nil;
}

// Holds the panel at the rate a frame-rate mode needs (Madeira's ProMotionIntent): without a display link asking for
// it, iOS keeps the panel at 60 Hz or lower.
@interface ShackPanelRate : NSObject
@end
@implementation ShackPanelRate
- (void)tick:(CADisplayLink *)link {}
@end

// Denormal flushing left on by native code is cleared when x86 code resumes. Native ARM code the game's threads run
// (Wine's unix side, Metal, Steam, the C runtime's _controlfp) can leave FPCR's FZ or FIZ set, and Wine's unix-call
// gateway does not save FPCR. FEX keeps its own MXCSR, so the game reads 0x1f80 (no flushing) while the CPU flushes, and
// writing MXCSR does not clear it. Unity's Mathf.Approximately(0, 0) is then false (Mathf.Epsilon * 8 flushes to 0) and
// the menus of IL2CPP games run down on their own once a key is pressed (Go Mecha Ball, Megabonk, SHINOBI; 11-29, a
// logging GameAssembly.dll: "M 0 1f80 0 0", 1.4e-45 * 8 = 0). FEX's enter_jit, where every return or jump from native
// code to x86 code passes, now clears FZ and FIZ first (a cave in the zero padding at the end of .text). A game that
// asks MXCSR for FTZ/DAZ itself gets it back only until its next call into native code; Apple's cores take denormals at
// full speed. The known xtajit64.dll builds only (0.2.0's, 0.3.4's, 0.3.23's); any other is left alone. enter_jit's first three
// instructions (mrs x17, TPIDRRO_EL0 / and #~7 / ldr [x17, #0x898]) stay as they are: the engine finds that pattern and
// changes 0x898 to the thread-slot offset it measures (11-29: a hook inside it read 0 and every program faulted at
// start). x23 is scratch (no x86 register lives there, and FEX's own way in already overwrites it).
// One cause is known since: Wine bug 60453, FPSR's exception bits restored into FPCR when a user-mode callback returns
// (IOC lands on FIZ). 0.3.4 has the fix, off unless MADEIRA_IOS_CALLBACK_FPCR=1, which MadeiraEngineRun sets.
static uint32_t branch(NSUInteger from, NSUInteger to) { return 0x14000000 | (((uint32_t)(to - from) >> 2) & 0x03ffffff); }
static NSString *patchDenormalFlush(NSString *engine) {
    static const struct { NSUInteger enter, cave; } builds[] = {{0x117cf4, 0x20dc00}, {0x14f98c, 0x265200}, {0x15082c, 0x266f00}};   // 0.2.0, 0.3.4, 0.3.23
    NSString *path = [engine stringByAppendingPathComponent:@"arm64ec-windows/xtajit64.dll"];
    NSMutableData *d = [NSMutableData dataWithContentsOfFile:path];
    if (!d) return @"xtajit64.dll missing";
    uint32_t *w = d.mutableBytes;
    for (size_t b = 0; b < sizeof builds / sizeof *builds; b++) {
        NSUInteger enter = builds[b].enter, cave = builds[b].cave;
        const struct { NSUInteger at; uint32_t was, now; } words[] = {
            {enter, 0xd53bd071, 0xd53bd071},                     // enter_jit: mrs x17, TPIDRRO_EL0
            {enter + 0x4, 0x927df231, 0x927df231},               //            and x17, x17, #~7
            {enter + 0x10, 0x52800030, branch(enter + 0x10, cave)},   //       mov w16, #1 -> b cave
            {cave, 0, 0xd53b4410},                               // cave: mrs x16, FPCR
            {cave + 0x4, 0, 0x927ffa17},                         //       and x23, x16, #~1          (FIZ)
            {cave + 0x8, 0, 0x9267faf7},                         //       and x23, x23, #~(1 << 24)  (FZ)
            {cave + 0xc, 0, 0xca170210},                         //       eor x16, x16, x23           (flags untouched)
            {cave + 0x10, 0, 0xb4000050},                        //       cbz x16, +8
            {cave + 0x14, 0, 0xd51b4417},                        //       msr FPCR, x23
            {cave + 0x18, 0, 0x52800030},                        //       mov w16, #1
            {cave + 0x1c, 0, branch(cave + 0x1c, enter + 0x14)}, //       b enter_jit + 0x14
        };
        const size_t n = sizeof words / sizeof *words;
        if (d.length < words[n - 1].at + 4) continue;
        BOOL original = YES, patched = YES;
        for (size_t i = 0; i < n; i++) {
            uint32_t v = w[words[i].at / 4];
            original &= v == words[i].was; patched &= v == words[i].now;
        }
        if (patched) return @"already";
        if (!original) continue;
        for (size_t i = 0; i < n; i++) w[words[i].at / 4] = words[i].now;
        return [d writeToFile:path atomically:YES] ? @"patched" : @"not writable";
    }
    return @"not a known xtajit64.dll: left alone";
}

// The engine's own constructor holds low address space for its app's JIT pool (madeira_early_va_claim) and, since 0.3,
// up to 1152 MB above whatever is in the way. Play's pool exists before the engine loads, so that hold would only keep
// the space from the game: given back at once.
static NSString *releaseEnginePoolHold(void *engine) {
    unsigned long *base = dlsym(engine, "madeira_early_pool_base"), *size = dlsym(engine, "madeira_early_pool_size");
    if (!base || !size || !*size) return nil;
    NSString *what = [NSString stringWithFormat:@"the engine's own pool hold given back (%lu MB at 0x%lx)", *size >> 20, *base];
    vm_deallocate(mach_task_self(), *base, *size);
    *base = 0; *size = 0;
    return what;
}

// The engine writes the registry every 30 s but not at the end, so what a game stored there last (Unity's PlayerPrefs)
// was lost. Once its Wine server's thread has ended, the registry is still in memory and its folders open, for nobody else
// to use: then Play can save it. Not before, while that thread may be writing.
static _Atomic(void *) g_unsaved;   // the engine, while a run that asks for this (saveRegistry) has its server
static NSString *saveRegistry(BOOL stop) {
    void *engine = atomic_exchange(&g_unsaved, NULL);   // once: a game can end by itself just as the player stops it
    if (!engine) return @"";
    int (*running)(void) = dlsym(engine, "wineserver_is_running"), (*ready)(void) = dlsym(engine, "wineserver_is_ready");
    void (*end)(void) = dlsym(engine, "wineserver_stop"), (*save)(void) = dlsym(engine, "flush_registry");
    if (!running || !ready || !ready() || !end || !save) return @"";
    // After the last program the engine ends the server itself. It waits for the thread, without a limit: not here.
    if (stop) dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ end(); });
    for (int i = 0; i < 300 && running(); i++) usleep(10000);   // 3 s at most: iOS gives an app that is closed about 5
    if (running()) return @"engine: registry NOT saved: its Wine server has not ended\n";
    save();
    return @"engine: registry saved\n";
}
NSString *MadeiraEngineStop(void) { return saveRegistry(YES); }

NSString *MadeiraEngineRun(NSDictionary *request, CAMetalLayer *layer) {
    NSMutableString *o = [NSMutableString string];
    NSString *dir = MadeiraEngineDirectory(), *dylib = [dir stringByAppendingPathComponent:@"MadeiraEngine.dylib"];   // WindowsKit.engineLibrary
    if (dir) [o appendFormat:@"engine: denormal flush cleared on return to x86 code (xtajit64.dll): %@\n", patchDenormalFlush(dir)];
    if (!dylib || ![NSFileManager.defaultManager fileExistsAtPath:dylib])   // before the pool: no address space pinned, no debugger waited for
        return [o stringByAppendingString:@"engine: Windows games are not set up (MacShack > Settings > Windows games)\n"];
    NSString *exe = request[@"run"], *game = request[@"game"];
    NSArray<NSString *> *screen = [request[@"screen"] ?: (game ? @"1408x648" : @"960x540") componentsSeparatedByString:@"x"];
    int screenW = screen.count == 2 ? screen[0].intValue : 960, screenH = screen.count == 2 ? screen[1].intValue : 540;
    vm_address_t image = 0; vm_size_t imageSize = 0;
    if (!FixedImageRange(request[@"gameExe"], &image, &imageSize)) imageSize = 0;
    size_t jitMB = [request[@"jitMB"] unsignedLongValue] ?: imageSize ? ShackPlayPoolBesideMB(gHeld, image, imageSize) : (game ? 896 : 384);   // Madeira's sizes: games, test programs
    if (imageSize && ShackPlayImageIsBig(imageSize)) setenv("MADEIRA_X64_IMAGE_NOCOPY", "1", 0);
    NSString *pool = preparePool(jitMB, image, imageSize);
    [o appendFormat:@"engine: %@\n", pool];
    if (!getenv("WINE_IOS_JIT_RX")) return o;
    BOOL (^poolReady)(void) = request[@"poolReady"];
    if (poolReady && !poolReady()) return [o stringByAppendingString:@"engine: not started: the run was over before its JIT pool was ready\n"];

    void *engine = dlopen(dylib.fileSystemRepresentation, RTLD_NOW | RTLD_GLOBAL);   // GLOBAL: DXMT dlsyms macdrv_functions
    if (!engine) return [o stringByAppendingFormat:@"engine: not loaded (%s)\n", dlerror()];
    NSString *hold = releaseEnginePoolHold(engine);
    if (hold) [o appendFormat:@"engine: %@\n", hold];
    int (*wineserverStart)(const char *) = dlsym(engine, "wineserver_start");
    int (*wineProcessStart)(const char *) = dlsym(engine, "wine_process_start");
    void (*setLayer)(CAMetalLayer *) = dlsym(engine, "madeira_display_set_layer");
    uint64_t (*presents)(void) = dlsym(engine, "madeira_frame_count");   // OpenGL's too
    void (*trapHandler)(void) = dlsym(engine, "jit_install_trap_handler");
    volatile int *quiet = dlsym(engine, "ws_log_quiet");
    int (*running)(void) = dlsym(engine, "wine_process_is_running");
    void (*vsync)(int32_t) = dlsym(engine, "madeira_set_vsync_locked");
    g_touch[0] = dlsym(engine, "winios_post_touch_down");
    g_touch[1] = dlsym(engine, "winios_post_touch_move");
    g_touch[2] = dlsym(engine, "winios_post_touch_up");
    g_padSet = dlsym(engine, "winios_gamepad_set_state");
    g_screenSize = dlsym(engine, "winios_screen_size");
    g_key = dlsym(engine, "winios_post_key");
    g_pointer = dlsym(engine, "winios_pointer");
    g_plainWindowsHost = dlsym(engine, "winios_compositor_set_host");
    g_gameClientRect = dlsym(engine, "winios_game_client_rect");
    g_listWindows = dlsym(engine, "winios_window_census");
    g_swapchainOf = dlsym(engine, "winios_swapchain_hwnd");
    g_swapchainAt = dlsym(engine, "winios_swapchain_hwnd_at");
    g_tellGameWindow = dlsym(engine, "winios_note_game_metal_hwnd");
    void (*keepList)(int) = dlsym(engine, "winios_window_census_enable");
    uint64_t (*plainFrames)(void) = dlsym(engine, "winios_surface_present_count");
    void (*cursorEnable)(void (*)(void)) = dlsym(engine, "winios_direct_cursor_enable");
    if (cursorEnable) { cursorEnable(cursorChanged); g_cursorGet = dlsym(engine, "winios_direct_cursor_get"); }
    if (!wineserverStart || !wineProcessStart || !setLayer || !presents || !trapHandler)
        return [o stringByAppendingString:@"engine: an entry point is missing\n"];
    if (gImageHeld || gLowHeld) [o appendFormat:@"engine: %@\n", releaseImageOnItsMap((const void *)wineserverStart)];
    if (getenv("WINEDEBUG")) {
        gWineDebug = strdup(getenv("WINEDEBUG"));
        rebindInEngine((const void *)wineserverStart, (struct rebinding){"setenv", (void *)engineSetenv, (void **)&gSetenv});
        [o appendFormat:@"engine: WINEDEBUG=%s kept (%@)\n", gWineDebug, gSetenv ? @"the engine's setenv redirected" : @"the engine has no setenv import"];
    }
    if (getenv("MADEIRA_CAGE_RELEASE") && !strcmp(getenv("MADEIRA_CAGE_RELEASE"), "1"))   // a game that needs every address (MACSHACK_BIGBLOCK)
        rebindInEngine((const void *)wineserverStart, (struct rebinding){"mmap", (void *)ShackPlayEngineMap, NULL});
    // Its sound's one unit, for a start on another output (play/PlaySound.h).
    rebindInEngine((const void *)wineserverStart, (struct rebinding){"AudioOutputUnitStart", (void *)PlaySoundUnitStart, NULL});
    rebindInEngine((const void *)wineserverStart, (struct rebinding){"AudioOutputUnitStop", (void *)PlaySoundUnitStop, NULL});
    ShackEngineBundleRedirect((const void *)wineserverStart, dir);   // the engine's own files: Windows/engine, not Play's bundle
    [o appendFormat:@"engine: loaded %@\n", dylib.lastPathComponent];
    // Unix halves of Play's own builtins (Windows/engine/aarch64-unix: lsteamclient, from windows-kit). This engine binds a
    // builtin it does not know to a stub table (its iOS loader keeps no unix_path for them), so Play loads each here, after
    // the engine whose exports they bind to, and hands its call table to the PE half: MONO_MACSHACK_UNIXLIB_<NAME> = the
    // table's address, and MONO_MACSHACK_UNIXLIB32_<NAME> = that of its table for 32-bit games (Madeira passes only Steam*,
    // FNA3D_* and MONO_* variables to Windows; windows-kit's lsteamclient patch reads them).
    NSString *unixDir = [dir stringByAppendingPathComponent:@"aarch64-unix"];
    for (NSString *so in [NSFileManager.defaultManager contentsOfDirectoryAtPath:unixDir error:nil]) {
        void *h = dlopen([unixDir stringByAppendingPathComponent:so].fileSystemRepresentation, RTLD_NOW);
        void *funcs = h ? dlsym(h, "__wine_unix_call_funcs") : NULL;
        NSString *name = [@"MONO_MACSHACK_UNIXLIB_" stringByAppendingString:so.stringByDeletingPathExtension.uppercaseString];
        void *funcs32 = h ? dlsym(h, "macshack_unix_call_wow64_funcs") : NULL;
        if (funcs32) setenv([name stringByReplacingOccurrencesOfString:@"UNIXLIB_" withString:@"UNIXLIB32_"].UTF8String,
                            [NSString stringWithFormat:@"%llx", (unsigned long long)(uintptr_t)funcs32].UTF8String, 1);
        if (funcs) setenv(name.UTF8String, [NSString stringWithFormat:@"%llx", (unsigned long long)(uintptr_t)funcs].UTF8String, 1);
        [o appendFormat:@"engine: unix library %@: %s\n", so, funcs ? [NSString stringWithFormat:@"call table %p -> %@", funcs, name].UTF8String : h ? "no __wine_unix_call_funcs" : dlerror()];
    }

    // What Madeira's library sets for a launch (its LibraryEntry.applyEnvironment/configureLaunch).
    NSString *gameDir = game ? [@"C:\\Program Files (x86)\\Steam\\steamapps\\common\\" stringByAppendingString:game] : nil;
    BOOL absolute = exe.length > 1 && [exe characterAtIndex:1] == ':';   // C:\... (steam.exe starting the game, for the Steam API in Windows games)
    setenv("MADEIRA_EXE", (gameDir && !absolute ? [NSString stringWithFormat:@"%@\\%@", gameDir, exe] : exe).UTF8String, 1);
    if (gameDir) setenv("MADEIRA_WORKDIR", [request[@"workdir"] ?: gameDir UTF8String], 1);   // the game's folder (or its own below it), whoever starts it
    setenv("MADEIRA_ARGS", [request[@"args"] ?: @"" UTF8String], 1);
    if (request[@"steamAppID"]) {   // Madeira's "Start with: The game": the program's own Steam identity (SteamAppId,
        setenv("MADEIRA_STEAM_APPID", [request[@"steamAppID"] description].UTF8String, 1);   // SteamGameId, SteamAppPath)
        setenv("MADEIRA_STEAM_APPPATH", (gameDir ?: @"C:\\").UTF8String, 1);
    }
    setenv("MADEIRA_SCREEN_W", @(screenW).stringValue.UTF8String, 1);
    setenv("MADEIRA_SCREEN_H", @(screenH).stringValue.UTF8String, 1);
    // What 0.2.0's app adds to every launch (MadeiraApp's init, configureLaunch, runWineFullSequence, LibraryBCD), unless
    // a game's .args set them: a program without a Steam identity of its own gets none (else the bridge gives every
    // program Thumper's, 356400); Windows.Gaming.Input sees the host pads; DXMT's census is throttled; a Unity IL2CPP game
    // (GameAssembly.dll beside its exe) suspends threads for real.
    if (!request[@"steamAppID"]) setenv("MADEIRA_NO_STEAM_IDENTITY", "1", 0);
    setenv("MADEIRA_WGI_HOST_PADS", "1", 0);
    setenv("MADEIRA_IOS_CALLBACK_FPCR", "1", 0);   // see patchDenormalFlush
    setenv("MADEIRA_EC_WOW_NTDLL", "1", 0);   // a 32-bit game under the 64-bit launcher gets its own aarch64 ntdll
    setenv("DXMT_CENSUS_THROTTLE", "1", 0);
    // Vulkan is off (a game's MACSHACK_VULKAN=1 turns it on). A Godot 4 game that asks hears "no driver" and draws another way,
    // with Direct3D 12 or OpenGL, instead of calling a function that isn't there. Only Godot's: with it, over the hill, whose DLSS
    // plugin links to Vulkan, had errors in its own tables on each of three starts and closed on two, and none without (iPad, 12-29).
    BOOL godot = ShackPlayIsGodot(request[@"gameExe"]);
    setenv("MADEIRA_VULKAN_OFF_ICD", godot ? "1" : "0", 0);
    if (godot) [o appendString:@"engine: made with Godot: it hears that there is no Vulkan driver\n"];
    setenv("MTL_HUD_INSIGHTS_ENABLED", "0", 0);
    // Plain windows are for who asks (Local Games: MADEIRA_GAME_WINDOWS=1 in its options), and only with all it takes here.
    setenv("MADEIRA_GAME_WINDOWS", "0", !(g_plainWindowsHost && g_gameClientRect && plainFrames && g_listWindows && g_swapchainOf &&
                                          g_swapchainAt && g_tellGameWindow && keepList));
    BOOL plainWindows = getenv("MADEIRA_GAME_WINDOWS")[0] != '0';   // as the engine reads it
    // DXGI's monitor is the one user32 names, and its mode list is user32's: DXMT's own defaults (for 64-bit programs) are
    // a private monitor handle and three modes. Unity matches the window's monitor against DXGI's outputs to list
    // resolutions; unmatched, Outer Wilds got none, took 0 x 0 as its default, applied it and crashed making a 0 x 0
    // render texture (11-14). Madeira's own app turns the pair on with a PC graphics card ("Report an NVIDIA GPU").
    // `DXMT_WSI_MONITOR_IDENTITY=0` in a game's launch options puts either back.
    setenv("DXMT_WSI_MONITOR_IDENTITY", "1", 0);
    setenv("DXMT_WSI_MODE_TABLE", "1", 0);
    NSString *il2cpp = [[request[@"gameExe"] stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"GameAssembly.dll"];
    if (il2cpp && [NSFileManager.defaultManager fileExistsAtPath:il2cpp]) setenv("MADEIRA_REAL_SUSPEND", "1", 0);
    BOOL d3dm = getenv("MACSHACK_ENGINE") && !strcmp(getenv("MACSHACK_ENGINE"), "d3dm");
    if (d3dm) PlayD3DMetalWatch();   // it is loaded with the game's Direct3D
    if (quiet) *quiet = 1;
    trapHandler();   // a later brk (no debugger now) is skipped instead of killing us, as in Madeira's app

    dispatch_sync(dispatch_get_main_queue(), ^{   // Madeira's MetalHostView layer: the program's image, aspect fit
        layer.device = MTLCreateSystemDefaultDevice();
        layer.pixelFormat = MTLPixelFormatBGRA8Unorm;
        layer.framebufferOnly = NO;   // DXMT may blit into the drawable
        layer.drawableSize = CGSizeMake(screenW, screenH);
        // Fit (the default), Fill (cropped) or Stretch: MacShackPlay.m's -pictureRect maps touches by the same gravity.
        NSString *scaling = request[@"scaling"];
        layer.contentsGravity = [scaling isEqual:@"fill"] ? kCAGravityResizeAspectFill : [scaling isEqual:@"stretch"] ? kCAGravityResize : kCAGravityResizeAspect;
        // The frame-rate limit, Madeira's modes: 1 = 60 (the default), 0 = the display's maximum, 2 = uncapped, 3 = 30,
        // 4 = 40. 30 needs DXMT's display pacing and 40 its 40 cap on a 120 Hz panel (the engine says which it has, after
        // it is told the panel's rate); without them the game runs at 60, as in Madeira's app.
        void (*panelRate)(int, int) = dlsym(engine, "madeira_set_display_max_fps");
        int (*has30)(void) = dlsym(engine, "madeira_dxmt_has_display_pacing"), (*has40)(void) = dlsym(engine, "madeira_dxmt_has_40_cap");
        int mode = request[@"fpsMode"] ? [request[@"fpsMode"] intValue] : 1, panel = (int)PlayGameHz();
        int intent = mode == 1 || mode == 3 ? 60 : panel;
        // The D3DMetal engine presents through Apple's D3DMetal, not DXMT, so DXMT's pacing never caps it (a 60 cap ran at
        // 120, iPad 12-11): D3DMetal's own cap instead, read when it makes its device.
        if (d3dm) {
            int cap = mode == 1 ? 60 : mode == 3 ? 30 : mode == 4 ? 40 : mode == 0 ? panel : 0;
            if (cap) setenv("D3DM_MAX_FPS", [NSString stringWithFormat:@"%d", cap].UTF8String, 1); else unsetenv("D3DM_MAX_FPS");
            [o appendFormat:@"engine: D3DMetal frame cap %@\n", cap ? @(cap) : @"off"];
        }
        if (panelRate) panelRate(panel, intent);
        if ((mode == 3 && !(panelRate && has30 && has30())) || (mode == 4 && !(has40 && has40() && panel >= 120)) || mode < 0 || mode > 4) { mode = 1; intent = 60; }
        if (vsync) vsync(mode);
        static CADisplayLink *rate;
        rate = [CADisplayLink displayLinkWithTarget:[ShackPanelRate new] selector:@selector(tick:)];   // the link retains its target
        rate.preferredFrameRateRange = CAFrameRateRangeMake(intent, intent, intent);
        [rate addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
        [o appendFormat:@"engine: frame-rate mode %d, panel %d Hz held at %d; scaling %@\n", mode, panel, intent, scaling ?: @"fit"];
        // Only when asked for: with these set, a HUD that iOS's Developer setting had turned on went away (iPad, 11-13).
        if ([request[@"hud"] boolValue]) layer.developerHUDProperties = @{@"mode": @"default", @"logging": @"default"};
        setLayer(layer);
        if (plainWindows) {   // over the picture, below Play's touch controls: without a host the engine takes the key window, above them
            UIView *view = (UIView *)layer.delegate;
            ShackPlainWindows *host = [[ShackPlainWindows alloc] initWithFrame:view.bounds];
            host.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            host.userInteractionEnabled = NO;   // a touch goes to Play's view, which passes it on in Windows' coordinates
            [view insertSubview:host atIndex:0];
            g_plainWindows = host;
            keepList(1);   // it also opens a window that starts minimized: there is no taskbar here to do it
        }
    });

    NSString *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES)[0];
    NSString *prefix = request[@"prefix"] ?: [docs stringByAppendingPathComponent:@"wine"];   // a Steam game's own, or Play's
    [NSFileManager.defaultManager createDirectoryAtPath:prefix.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
    static dispatch_source_t status;   // Documents/engine-status.txt every 2 s: devicectl copies only the first 10 MB
    status = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0));
    dispatch_source_set_timer(status, DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC, NSEC_PER_SEC / 4);   // of a long engine log
    dispatch_source_set_event_handler(status, ^{
        task_vm_info_data_t vi = {0}; mach_msg_type_number_t n = TASK_VM_INFO_COUNT;
        task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&vi, &n);
        // Addresses can run out long before memory: what is left of all that iOS gives an app.
        NSString *lists = PlayListCount() ? [NSString stringWithFormat:@", %u command lists", PlayListCount()] : @"";
        NSString *line = [NSString stringWithFormat:@"%@ presents %llu footprint %llu MB limit %llu MB, addresses left %llu MB%@\n", NSDate.date, presents(),
                          vi.phys_footprint >> 20, (vi.phys_footprint + os_proc_available_memory()) >> 20, PlayAddressesLeft() >> 20, lists];
        [line writeToFile:[docs stringByAppendingPathComponent:@"engine-status.txt"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
    });
    dispatch_resume(status);
    rotateEngineLog(NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES)[0]);   // before the engine opens it
    // A new prefix gets Madeira's template (user.reg included, written over whatever is there) when wineserver_start seeds
    // it, so Play's registry writes for the game (beforeServer) go after an explicit seed here and before the server
    // reads the registry. Seeding is idempotent: wineserver_start's own call is then one stat of .update-timestamp.
    void (*seed)(const char *) = dlsym(engine, "madeira_seed_prefix_if_needed");
    if (seed) seed(prefix.fileSystemRepresentation);
    NSUInteger dead = PlayRemoveOtherEngineLinks(prefix, MadeiraEngineDirectory());
    if (dead) [o appendFormat:@"engine: %lu links to another engine's files removed\n", (unsigned long)dead];
    void (^beforeServer)(void) = request[@"beforeServer"];
    if (beforeServer) beforeServer();
    [o appendFormat:@"engine: wineserver_start %d (%@)\n", wineserverStart(prefix.fileSystemRepresentation), prefix];   // seeds the prefix
    if (game) [o appendFormat:@"engine: %@\n", linkGame(prefix, game, request[@"gameDir"])];
    // Before the Windows process, as Madeira's app (MADEIRA_FAST_SERVER_START): the server ready, 2 s at most.
    int (*serverRunning)(void) = dlsym(engine, "wineserver_is_running"), (*serverReady)(void) = dlsym(engine, "wineserver_is_ready");
    for (int i = 0; i < 200 && serverRunning && serverReady && serverRunning() && !serverReady(); i++) usleep(10000);
    // NotProton's steam.exe exits when only "system" processes are left: Wine signals that event once no user program has
    // run for the server's persistence time (Wine's default 3 s). Madeira's in-app server never times out (main_ios.c),
    // so for NotProton's launch Play restores Wine's default once the server is up. After the game has quit, the server
    // then shuts down as NotProton's Wine does: the event, a registry flush, and its thread ends (Madeira: pthread_exit).
    int64_t *persist = request[@"wineDefaultShutdown"] ? dlsym(engine, "master_socket_timeout") : NULL;
    if (persist) *persist = 3 * -10000000LL;   // timeout_t: relative, in 100 ns ticks
    if (!persist && [request[@"saveRegistry"] boolValue]) atomic_store(&g_unsaved, engine);   // a server that shuts down by itself saves, and frees the registry
    [o appendFormat:@"engine: wine_process_start %d\n", wineProcessStart(prefix.fileSystemRepresentation)];

    // Until the program exits (a game), or `seconds` of frames (default 20, Madeira's test programs); 2 min for a first
    // frame, counted once a Heroic game's setup steps are over (setupStarted, play/PlaySetup.h): installers draw nothing.
    // D3DMetal presents on its own, which the engine's frame count never sees: no first-frame limit on that engine (it
    // ended every game at 2 min, Go Mecha Ball on the iPad 12-11), the program's exit ends the run.
    double seconds = [request[@"seconds"] doubleValue] ?: (game ? 86400 : 20);
    NSString *setupStarted = request[@"setupStarted"];
    CFAbsoluteTime start = CFAbsoluteTimeGetCurrent(), clock = start, first = d3dm ? start : 0;
    BOOL exited = NO, drawn = NO;
    uint64_t counted = 0;
    while (first || !PlayFirstFrameOverdue(CFAbsoluteTimeGetCurrent(), &clock, setupStarted)) {
        uint64_t all = presents();
        if (!drawn && (all || (d3dm && CFAbsoluteTimeGetCurrent() - start > 15))) {
            drawn = YES;
            dispatch_async(dispatch_get_main_queue(), ^{ [NSNotificationCenter.defaultCenter postNotificationName:MadeiraEngineFirstPicture object:nil]; });
        }
        if (!first && (all || (plainWindows && plainFrames()))) first = CFAbsoluteTimeGetCurrent();   // a launcher waits for the player
        if (plainWindows) {
            BOOL drew = all != counted;
            counted = all;
            dispatch_async(dispatch_get_main_queue(), ^{ lookAtPlainWindows(drew, layer.drawableSize); });
        }
        if (first && CFAbsoluteTimeGetCurrent() - first > seconds) break;
        if (running && !running() && CFAbsoluteTimeGetCurrent() - start > 5) { exited = YES; [o appendString:@"engine: the Windows program exited\n"]; break; }
        usleep(250000);
    }
    if (exited) [o appendString:saveRegistry(NO)];
    uint64_t n = presents();
    if (gLowSize) [o appendFormat:@"engine: %u pieces of the libraries' space were given to the engine\n", (unsigned)gLowPieces];
    [o appendFormat:@"engine: input: %llu touch events, %llu pad updates, %llu key changes, %llu pointer events\n", (unsigned long long)g_touches,
        (unsigned long long)g_pads, (unsigned long long)g_keys, (unsigned long long)g_pointers];
    [o appendFormat:@"engine: %@; %llu presents%@\n",
        d3dm ? @"frames not counted on D3DMetal"
        : first ? [NSString stringWithFormat:@"first frame %.1f s after start%@", first - start,
                   setupStarted ? [NSString stringWithFormat:@" (setup steps over at %.1f s)", clock - start] : @""]
        : setupStarted && ![NSFileManager.defaultManager fileExistsAtPath:setupStarted] ? @"NO frame: the setup steps never reached the game (no started.txt)"
        : setupStarted && clock > start ? [NSString stringWithFormat:@"NO frame in 120 s after the setup steps (over at %.1f s)", clock - start]
        : g_black ? @"NO frame in 120 s: its window fills the whole screen without 3D" : @"NO frame in 120 s",   // MacShack looks for these words
        n, first && !d3dm ? [NSString stringWithFormat:@", %.1f fps", n / (CFAbsoluteTimeGetCurrent() - first)] : @""];
    if (d3dm) [o appendFormat:@"engine: D3DMetal: %@\n", PlayListReport()];
    if (plainFrames && plainFrames()) [o appendFormat:@"engine: %llu images of plain windows\n", plainFrames()];
    [o appendFormat:@"--- madeira-log.txt (tail)\n%@\n", logTail([docs stringByAppendingPathComponent:@"madeira-log.txt"], 6000)];
    return o;
}
