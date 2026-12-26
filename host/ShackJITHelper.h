#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// Documents/StikJIT/pairingFile.plist: the device's remote-pairing record (the one StikDebug uses).
NSURL *ShackJITPairingFileURL(void);

// Starts the MacShackJIT extension (jithelper/) for a process MacShack started (MacShack Play): it attaches the debugger
// and serves ShackJITPoolSetup's prepare/detach breakpoints. `done` runs on `queue` with the helper's log and
// ok = NO when it failed (VPN off, bad pairing, DDI, script error) or was interrupted.
void ShackJITHelperStartForPID(pid_t pid, dispatch_queue_t queue, void (^done)(BOOL ok, NSString *log));

NS_ASSUME_NONNULL_END
