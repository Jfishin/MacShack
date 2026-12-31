// A pad's state as ShackHID encodes it, and the page of memory MacShack Play shares it through. iOS gives a pad's input
// to the app in front only, and a game's Steam Input is done by Steam, in MacShack behind it: Play writes what its pads
// say (play/PlayPads.m), MacShack's ShackHID reads it for the pads Steam sees (host/ShackPadLink.m).
#import <GameController/GameController.h>
#include <stdatomic.h>
#include <string.h>
#include <time.h>

typedef struct { float lx, ly, rx, ry, lt, rt; BOOL up, down, left, right; uint32_t buttons; } PadInput;   // buttons: report bits
enum { kA = 1 << 0, kB = 1 << 1, kX = 1 << 3, kY = 1 << 4, kLB = 1 << 6, kRB = 1 << 7, kMenu = 1 << 11, kGuide = 1 << 12, kLS = 1 << 13, kRS = 1 << 14, kView = 1 << 16 };

static inline void ShackPadRead(GCExtendedGamepad *g, PadInput *in) {   // without Guide: iOS's own on a real pad
    *in = (PadInput){ g.leftThumbstick.xAxis.value, g.leftThumbstick.yAxis.value, g.rightThumbstick.xAxis.value, g.rightThumbstick.yAxis.value,
        g.leftTrigger.value, g.rightTrigger.value, g.dpad.up.isPressed, g.dpad.down.isPressed, g.dpad.left.isPressed, g.dpad.right.isPressed, 0 };
    in->buttons = (g.buttonA.isPressed ? kA : 0) | (g.buttonB.isPressed ? kB : 0) | (g.buttonX.isPressed ? kX : 0) | (g.buttonY.isPressed ? kY : 0)
        | (g.leftShoulder.isPressed ? kLB : 0) | (g.rightShoulder.isPressed ? kRB : 0) | (g.buttonMenu.isPressed ? kMenu : 0)
        | (g.leftThumbstickButton.isPressed ? kLS : 0) | (g.rightThumbstickButton.isPressed ? kRS : 0) | (g.buttonOptions.isPressed ? kView : 0);
}

// One writer, any readers: `turn` is odd while the writer is at it. `at` is when (0: nobody writes), so a game that left
// the front, or died, holds no button down.
enum { kPadLinkPads = 4, kPadLinkOff = -1, kPadLinkBusy = -2 };
typedef struct { _Atomic uint32_t turn; uint32_t count; uint64_t at; PadInput pads[kPadLinkPads]; } ShackPadLink;

static inline uint64_t ShackPadLinkNow(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW); }   // the same in both processes
static inline void ShackPadLinkWrite(ShackPadLink *l, const PadInput *pads, uint32_t count, uint64_t at) {
    uint32_t turn = atomic_load_explicit(&l->turn, memory_order_relaxed);
    atomic_store_explicit(&l->turn, turn | 1, memory_order_relaxed);
    atomic_thread_fence(memory_order_release);
    l->count = MIN(count, (uint32_t)kPadLinkPads); l->at = at;
    if (l->count) memcpy(l->pads, pads, l->count * sizeof *pads);
    atomic_store_explicit(&l->turn, (turn | 1) + 1, memory_order_release);
}
// How many pads the game in front has, their state in `pads`; kPadLinkOff when no game is, kPadLinkBusy: look again later.
static inline int ShackPadLinkRead(const ShackPadLink *l, PadInput pads[kPadLinkPads], uint64_t now) {
    uint32_t turn = atomic_load_explicit(&((ShackPadLink *)l)->turn, memory_order_acquire);
    uint32_t count = MIN(l->count, (uint32_t)kPadLinkPads); uint64_t at = l->at;
    memcpy(pads, l->pads, sizeof l->pads);
    atomic_thread_fence(memory_order_acquire);
    if (turn & 1 || atomic_load_explicit(&((ShackPadLink *)l)->turn, memory_order_relaxed) != turn) return kPadLinkBusy;
    return !at || (now > at && now - at > 250 * NSEC_PER_MSEC) ? kPadLinkOff : (int)count;
}
