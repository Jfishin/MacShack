#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// Silence on a mixable playback session, for an app that must go on behind another one: with UIBackgroundModes audio, iOS
// keeps a playing app running in the background; mixable, so neither MacShack nor the game interrupts the other's audio.
// A call or Siri ends it, and so does a change of the sound hardware (AirPods): it then starts again by itself.
// `said` gets what came of every start: "playing", or the reason. Both functions are for `queue` (serial), where later starts run.
void ShackSilenceStart(dispatch_queue_t queue, void (^said)(NSString *words));
void ShackSilenceStop(void);

NS_ASSUME_NONNULL_END
