#import <Foundation/Foundation.h>
#import <mach/mach.h>

// What this app's pads say, written 125 times a second to MacShack's page while the game is in front (host/ShackPadLink.h).
// Returns a line for the log.
NSString *PlayPadsShare(mach_port_t page);
