#import <Foundation/Foundation.h>
#import <QuartzCore/QuartzCore.h>

NS_ASSUME_NONNULL_BEGIN

// Runs a Windows program with Madeira's engine in MacShack Play, drawing into `layer` (Play's own, on screen).
// `request`: run (an exe in Madeira's arm64ec-windows such as cube-x64.exe, a Z:\ path, or with `game` the exe's path in
// the game's folder), game + gameDir (a Steam game's folder name and where it is: linked into the prefix at
// C:\Program Files (x86)\Steam\steamapps\common\<game>), steamAppID, prefix (default Documents/wine), args, screen
// ("960x540"; games 1408x648 unless Play gives the device's, PlayOptions.h), scaling ("fill", "stretch"; default fit),
// fpsMode (Madeira's: 1 = 60, the default; 0 display maximum, 2 uncapped, 3 = 30, 4 = 40), hud (Metal's HUD on the layer), jitMB (MacShack points its JIT helper at this
// pid first; default 384, games 896), seconds (of frames; default 20, games until they exit), poolReady (a block,
// `BOOL (^)(void)`, run once the JIT pool is there; NO: the program is not started), beforeServer (a block,
// `void (^)(void)`, run once the prefix is seeded and before its Wine server starts), saveRegistry (once more when the
// program has ended, and in MadeiraEngineStop: the engine saves it only every 30 s). Returns a report when
// the program exits, after `seconds` of frames, or after 2 min without a frame (with MADEIRA_GAME_WINDOWS=1 in the
// environment a plain Windows window is one). Blocks; call off the main thread.
NSString *MadeiraEngineRun(NSDictionary *request, CAMetalLayer *layer);
// Call when Play is about to end with the program still running: with saveRegistry the registry is saved first, and the
// program stands still from then on. Returns a line for the report, empty when there was nothing to do.
NSString *MadeiraEngineStop(void);

// One controller as Windows' XInput sees it (the layout of Madeira's struct winios_gamepad, v0.1.1): XINPUT_GAMEPAD_*
// button bits, sticks -32767...32767 with +y up, triggers 0...255.
typedef struct {
    uint32_t packet;   // set by MadeiraEnginePad: it advances only when the state changes
    uint16_t buttons;
    uint8_t left_trigger, right_trigger;
    int16_t lx, ly, rx, ry;
    uint8_t connected;
    uint8_t reserved[3];
} ShackPadState;
_Static_assert(sizeof(ShackPadState) == 20, "winios_gamepad layout");

// Input for the engine: a touch (phase 0 down, 1 move, 2 up; x, y 0...1 across the program's image) and pad `index`'s
// state (NULL: disconnected). Dropped until the engine is loaded; MadeiraEnginePad says whether it was taken.
void MadeiraEngineTouch(NSInteger phase, double x, double y);
BOOL MadeiraEnginePad(NSInteger index, const ShackPadState *_Nullable state);

// A hardware keyboard and mouse (play/PlayInput.m), as the engine takes them: a Windows virtual key going down or up;
// a pointer event with Windows' MOUSEEVENTF_* flags (a relative move in pixels, or with ABSOLUTE the program's screen
// position; a button; a wheel with its delta in `data`). Dropped until the engine is loaded.
void MadeiraEngineKey(int virtualKey, BOOL down);
void MadeiraEnginePointer(int x, int y, unsigned flags, unsigned data);
// Whether the program shows a mouse cursor (NO: it hid it, as a game does for camera look). YES until a program has
// said either way, and when the engine cannot tell.
BOOL MadeiraEngineCursorShown(void);
// The program's screen size now (a game may change the display mode); zero before a program runs.
CGSize MadeiraEngineScreen(void);
// A point of the program's picture (0...1 from its top left) as a position on that screen: the picture of a game that runs
// in a window is only the inside of the window. Main thread.
CGPoint MadeiraEnginePoint(double x, double y, CGSize screen);
// Whether plain Windows windows (a message box, a launcher, a game without 3D) have the screen, not a game's 3D picture.
// They show as the whole Windows screen (MadeiraEngineScreen) fitted into Play's view. Main thread.
BOOL MadeiraEngineShowsPlainWindows(void);
// What a program that may show plain windows has on the screen, told when it changes. Main thread.
extern NSNotificationName const MadeiraEngineScreenChanged;
// Once, on the main thread: the game draws 3D. D3DMetal's pictures can't be counted: 15 s after its start there.
extern NSNotificationName const MadeiraEngineFirstPicture;
// No 3D picture yet, or none any more: a launcher, whose buttons an on-screen controller would cover, or a game without 3D.
BOOL MadeiraEngineHasNoPicture(void);
// For 20 s now a window without 3D has filled the whole Windows screen, which the engine can't show.
BOOL MadeiraEngineStaysBlack(void);

// Call first in main(): holds the low address space the engine's JIT pool needs until MadeiraEngineRun asks for the pool.
void MadeiraEngineHoldPoolSpace(void);
// Whether it could hold too little for a big game. `exe`: one fixed at its link base needs its own range and a small pool.
// What it got then; nil: enough.
NSString *_Nullable MadeiraEnginePoolSpaceIsShort(NSString *exe);
// How often such a start is tried once more, in a new Play.
int MadeiraEngineStartsAgain(NSString *exe);
// A Mac game in this process instead (no Madeira pool will come): the space held at launch is the game's.
void MadeiraEngineReleasePoolSpace(void);

// Windows/engine in the App Group (MacShack's Set up Windows games, host/WindowsKit.swift): the engine and the files it
// reads beside it, laid out as Madeira's app bundle has them. nil without the App Group.
NSString *_Nullable MadeiraEngineDirectory(void);

NS_ASSUME_NONNULL_END
