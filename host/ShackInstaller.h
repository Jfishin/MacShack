#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
/// Imports a clean macOS app from Documents/Staging. Call on a background queue.
@interface ShackInstaller : NSObject
+ (nullable NSString *)installAppAtPath:(NSString *)appPath error:(NSError **)error;
/// Returns nil without an error when this game has no on-device installation.
+ (nullable NSString *)preparedCodeRootForAppPath:(NSString *)appPath error:(NSError **)error;
/// A Mac game for MacShack Play: its data stays where it is (the App Group's Games, Steam's library), its arm64 code is
/// prepared and signed with Play's identifier into guests/Play.<app name> and reused while its sources, MacShack and the
/// signing profile are unchanged. An Intel game runs under AArchX from its own folder (the code root returned).
/// steam: a game Steam installed (guests/Play.Steam.<app name>), so the same game staged in Local Games keeps its own copy.
+ (nullable NSString *)playCodeRootForAppPath:(NSString *)appPath guests:(NSString *)guests identifier:(NSString *)identifier steam:(BOOL)steam error:(NSError **)error;
/// A game on the external drive: `place` (library id and path in it) says which one it is, as the drive may come back at another
/// path. Nothing is written into its folder. runs: the .app to start, on the device when files of it had to be unpacked there.
+ (nullable NSString *)playCodeRootForDriveAppPath:(NSString *)appPath place:(NSString *)place guests:(NSString *)guests identifier:(NSString *)identifier steam:(BOOL)steam runs:(NSString *_Nullable *_Nullable)runs error:(NSError **)error;
/// "x86_64" or "i386" for an Intel game (from its main executable's slices, nothing prepared), nil for an arm64 one.
+ (nullable NSString *)translationForAppPath:(NSString *)appPath;
+ (BOOL)requiresJITAtAppPath:(NSString *)appPath;
/// An Intel (x86_64-only) game, run under AArchX translation rather than prepared and signed.
+ (BOOL)translatesAtAppPath:(NSString *)appPath;
/// Restores staged data after an interrupted, uncommitted import. Call before scanning games.
+ (BOOL)recoverInterruptedInstallsWithError:(NSError **)error;
@end
NS_ASSUME_NONNULL_END
