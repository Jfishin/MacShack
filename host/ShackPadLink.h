#import <Foundation/Foundation.h>
#import <mach/mach.h>

// The pads of a Steam game in MacShack Play, for Steam's own input handling (Steam Input): a page of memory that Play
// writes (play/PlayPads.m) and ShackHID reads (shims/IOKit/ShackPadState.h). MacShack only; any thread.
mach_port_t ShackPadLinkPort(void);        // a game asks for the page: a send right the caller gives away; null without Steam's ShackHID
void ShackPadLinkEnd(void);                // that game is over
BOOL ShackPadLinkGameInFront(void);        // Play is the app in front right now, with that game
void ShackPadLinkSteamKnows(BOOL game);    // what Steam was last told is in front: its pads rest until that is the game
