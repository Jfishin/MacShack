#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
// Node.js as a MacShack guest: nodejs.org's official darwin-arm64 `node` (prep/node/fetch_node.sh pins it), prepared and
// signed on the device like the Steam client's images and run in this process on its own thread, without JIT.

// Prepares and signs nodeBinary into Library/Guests/Node/node and returns that path. The prepared copy is reused while
// the source, MacShack and the signing profile are unchanged (Library/Guests/Node/node.plist records them).
NSString *_Nullable ShackNodePrepare(NSString *nodeBinary, NSError **error);
// Runs the prepared Node's main on its own thread with `--jitless` and then args; env is set in this process's
// environment first (Node and MacShack share one). Returns once Node's image is loaded. ended (any thread) gets the
// status when main returns or Node calls exit/_exit, which end Node only. One Node per process: its image cannot be
// unloaded, so a second start is refused.
BOOL ShackNodeStart(NSString *prepared, NSArray<NSString *> *args, NSDictionary<NSString *, NSString *> *env,
                    void (^ended)(int status), NSError **error);
NS_ASSUME_NONNULL_END
