// What play/PlayOverlay.swift asks of the rest of MacShack Play, as stand-ins; `gScreen` is the TV's view (test_windows_splash.swift).
#import "../../play/MacShackPlay-Bridging-Header.h"
UIView *gScreen;
void TestScreen(UIView *view) { gScreen = view; }
UIView *PlayDisplayView(void) { return gScreen; }
UIInterfaceOrientationMask PlayDisplayOrientations(void) { return UIInterfaceOrientationMaskAll; }
NSInteger PlayGameHz(void) { return 60; }
void PlayRequestGameQuit(void) {}
void PlayToggleKeyboard(void) {}
int PlayFrameCap(void) { return 0; }
void PlaySetFrameCap(int fps) {}
BOOL PlaySteamMenuReady(void) { return NO; }
void PlaySteamMenuOpen(void) {}
void ShackPlayRemoteMove(double dx, double dy) {}
void ShackPlayRemoteButton(NSInteger button, BOOL down) {}
void ShackPlayRemoteScroll(double dx, double dy) {}
void ShackPlayRemoteKey(NSInteger hidUsage, BOOL down) {}
