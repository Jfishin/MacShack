#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
// A Mac game on an external drive that has files macOS compressed (ShackCompressed.h), which iPadOS can't read there. Those
// are unpacked onto the device once; the game runs from a folder of its name in `root` that has them, and links to the drive
// for everything else. Nothing on the drive changes.
// The folder to run the game from: `app` itself when it has no such file. nil: *error is a sentence for the screen.
// copies: the drive's path of each unpacked file, and where its copy is. place: which game it is, wherever the drive appears.
// look: go through its files again, even if nothing seems to have changed.
NSString *_Nullable ShackMirror(NSString *app, NSString *place, NSString *root, BOOL look,
                                NSDictionary<NSString *, NSString *> *_Nullable *_Nonnull copies, NSError **error);
// What the last look found, for the log; once.
NSString *_Nullable ShackMirrorReport(void);
// Posted while it unpacks: the object is a line for the screen.
extern NSString *const ShackGamePreparing;
NS_ASSUME_NONNULL_END
