#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// Steam's menu for the game that runs here (host/ShackSteamMenu.h): it is on MacShack's screen, so Play opens MacShack and
// the game goes on behind it. A game Steam started only. `macshack` is MacShack's URL scheme. Main thread.
void PlaySteamMenuStart(NSString *macshack, void (^note)(NSString *line));
BOOL PlaySteamMenuReady(void);   // for the island menu's button
void PlaySteamMenuOpen(void);

NS_ASSUME_NONNULL_END
