#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// A Steam library in a folder on an external drive (ShackDrive.h), for MacShack's Steam. Steam is not given that library, as it would update, repair
// and tidy it at its own start. It gets one of MacShack's own, <App Group>/SteamDrive/<library>-<folder>: a manifest for each game
// that is complete on the drive, made from the drive's, and a link to the game's folder there. So the games' C: drives and
// everything else Steam keeps are on this device, and the drive's manifests are only read. A guard on Steam's file calls keeps
// Steam from changing the games through the links, and from downloading into that library.
// If the player lets it (writable), Steam updates those games and installs new ones: their folders and the downloads are on the
// drive, and what became of each game goes into the drive's manifests, for the computer's Steam. Games left out stay guarded.

// The Steam libraries in an open folder: @"" (the folder is one) and the names of folders in it. Reads the drive.
NSArray<NSString *> *ShackSteamDriveFind(NSURL *folder);

// One game of such a library.
@interface ShackSteamDriveGame : NSObject
@property (nonatomic, readonly) NSString *app, *name, *folder;     // Steam's number; the folder in steamapps/common
@property (nonatomic, readonly) BOOL windows;
@property (nonatomic, readonly, nullable) NSString *left;          // why Steam isn't given it; nil: it is
@end

// All its games. installed: those Steam has on this device. noWindows: why Windows games can't run; nil: they can. Looks through
// each game's folder, and writes nothing. here: where Steam may write, the games it has in that library already; nil: it may not.
NSArray<ShackSteamDriveGame *> *ShackSteamDriveLook(NSURL *library, NSSet<NSString *> *installed, NSString *_Nullable noWindows, NSSet<NSString *> *_Nullable here);
NSSet<NSString *> *ShackSteamDriveInstalled(NSString *steamRoot, NSURL *group);

// Before Steam starts, off the main thread. places: "<library id>/<folder>", as ShackSteamDriveFind names it. Each that is ready
// within `seconds` is laid out for ShackSteamDriveSetup; the names of the others come back, with why. The first time, the drive's
// manifests are copied to backup/<place>/first; the others go to its `latest`, to compare them. log: what was decided for each game.
// writable: those of the places where Steam may update games and install new ones.
NSArray<NSString *> *ShackSteamDrivePrepare(NSArray<NSString *> *places, NSSet<NSString *> *_Nullable writable, NSURL *group, NSString *steamRoot, NSURL *backup,
                                            NSURL *_Nullable log, NSString *_Nullable noWindows, double seconds);
// Right before steam_osx runs: what is ready joins Steam's libraries, with the tool that fits each game's files (config.vdf); any
// other such library leaves the list. Nothing ready: only that. windows: Steam Play is in place; NO: the drive's Windows games stay out.
void ShackSteamDriveSetup(NSString *steamRoot, NSURL *_Nullable group, BOOL windows);
// Then the guard. next: the function to go on to for a symbol (the case-correcting ones); NULL: the system's.
void ShackSteamDriveGuard(void *_Nullable (*_Nullable next)(const char *symbol));
// Steam ended: what it did last goes to the drive at once. Not on the main thread, a drive may hang.
void ShackSteamDriveEnd(void);
NSArray<NSString *> *ShackSteamDriveGuarded(void);     // the symbols it covers

// A path in one of those libraries that Steam starts: where it is on the drive, now. library: whose folder Play opens first (nil: the
// path is none of these, and comes back as it was). nil: why says what is wrong. Blocks, 10 s at most.
NSString *_Nullable ShackSteamDriveResolve(NSString *path, NSString *_Nullable *_Nonnull library, NSString *_Nullable *_Nullable place, NSString *_Nullable *_Nonnull why);

// What became of Steam's manifests and of the drive's since the start, also in the log. Any thread but main.
NSString *ShackSteamDriveReport(void);

NS_ASSUME_NONNULL_END
