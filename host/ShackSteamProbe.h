#import <Foundation/Foundation.h>

// Prepares and signs the Steam client tree at source (…/Steam, Valve's files) into guest (…/Steam, removed first): every
// arm64 image but the programs Steam would start, symlinks as they are, then Steam Helper's and a game's private sets.
// progress (any thread, may be nil) gets images done and the total. Returns "<image>: <reason>" per failure, empty when
// everything prepared.
NSArray<NSString *> *ShackSteamPrepare(NSString *source, NSString *guest, void (^progress)(NSUInteger done, NSUInteger total));
// Steam Helper's private images: Steam's original (bundle-relative) -> the prepared copy's path in the code folder.
NSDictionary<NSString *, NSString *> *ShackSteamHelperFiles(void);
// The same for the private Steam client API of a game Steam starts (steamclient_g and its tier0/vstdlib/audio).
NSDictionary<NSString *, NSString *> *ShackSteamGameFiles(void);
// Prepares and signs those not in the code folder yet (a Steam prepared by an older MacShack), and Steam's steamclient
// again when it is not as `steamPlay` wants it: Steam Play's patches while Windows games are on (ShackSteamPlay.m),
// Valve's own instructions otherwise. Before Steam starts.
void ShackSteamPrepareHelperFiles(BOOL steamPlay);
// MacShack Play's Steam images: the game set above plus tier0's crash handler and Breakpad, signed again with Play's
// identifier into <group>/SteamClient (same paths as in the code folder). Returns what it did, for the log.
NSString *ShackSteamPreparePlayFiles(NSURL *group, NSString *identifier);
