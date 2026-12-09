// What MacShack Play's island menu (PlayOverlay.swift) asks of the running Mac game (play/MacShackPlay.m).
void PlayRequestGameQuit(void);   // the game quits as on a Mac; Play ends it 15 s later if it has not
void PlayToggleKeyboard(void);    // the iOS keyboard for the game (libShackAppKit)
int PlayFrameCap(void);            // the game's frame cap now, 0 = uncapped
void PlaySetFrameCap(int fps);     // at once; MacShack keeps it as the game's own cap when the game ends
