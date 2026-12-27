#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// What happens to Play when the player goes to Steam's menu and back, or a TV or monitor comes and goes, as lines for a log
// that outlives the run. On 2026-12-27 iOS twice ended Play for a scene update that took too long, with Play's main thread
// idle: the lines tell a switch iOS never made from a main thread that stood still and from a Play that iOS had suspended.
// `say` comes from any queue. Main thread, once.
void PlaySwitchesStart(void (^say)(NSString *line));

NS_ASSUME_NONNULL_END
