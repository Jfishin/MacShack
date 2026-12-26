#import <Foundation/Foundation.h>
// An Intel game under AArchX (libOcerz): its main on a thread of its own that reports the end through ShackGuestEnded.
// Needs SHACK_JIT_POOL (ShackJITPoolSetup).
BOOL ShackStartTranslated(NSString *exePath, NSArray<NSString *> *args, NSError **error);
// The game's Steam API (libShackSteamClient, `shim`): libOcerz's sem_open/shm_open/semctl/popen/pclose imports become the
// shim's (NO when it is not loaded); then, for a host symbol the game asks for, the shim's IPC answer or its stub where
// nothing else defines the name, NULL otherwise.
BOOL ShackTranslatedSteamUse(void *shim);
void *ShackTranslatedSteamSymbol(void *shim, const char *name);
