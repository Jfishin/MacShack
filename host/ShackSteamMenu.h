#import <Foundation/Foundation.h>

// Steam's own menu for a running game (Resume, Controller Settings, Exit Game), over Big Picture. Steam cannot draw over a
// game here: it is another app's screen, and iOS gives an app no GPU behind another one. So the menu comes with MacShack:
// whenever MacShack comes to the front while a game Steam started runs in MacShack Play (Guide, its combos in ShackGuide.h, or the island menu,
// play/PlaySteamMenu.m, or the app switcher), Steam shows it. Not between two
// starts of Play for one game. Resume goes back to the game (ShackSteamClient.m, with ShackSteamWeb.m's change to Steam's script),
// and so does Guide. Main thread, with the Steam client's start (not silent Steam's: it has no windows).
void ShackSteamMenuInstall(void);
