#import <AudioToolbox/AudioToolbox.h>
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// The game's sound goes on when its output goes or another comes (a monitor or AirPods), and after a call or Siri: neither
// Madeira's engine nor a Mac game starts it again by itself. `note` gets a line for each, on any queue. Call once.
void PlaySoundFollow(void (^note)(NSString *line));

// Madeira's engine calls these instead of AudioOutputUnitStart and -Stop (play/MadeiraEngine.m): its one unit is known then.
OSStatus PlaySoundUnitStart(AudioUnit unit);
OSStatus PlaySoundUnitStop(AudioUnit unit);

NS_ASSUME_NONNULL_END
