#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// The folder on an external drive that Local Games reads games from.
// The player picks it in MacShack, then in MacShack Play: iOS gives each app its own access. Each app's bookmarks, and the
// library's id, are kept in the App Group's drive.plist; the same id is in a marker file in the folder. In both apps.
typedef NS_ENUM(NSInteger, ShackDriveState) {
    ShackDriveStateNone,    // no folder chosen
    ShackDriveStateHalf,    // in MacShack only
    ShackDriveStateReady,   // in both
};
extern NSString *const ShackDriveMarker;         // the marker's name
extern NSErrorDomain const ShackDriveErrorDomain;
typedef NS_ERROR_ENUM(ShackDriveErrorDomain, ShackDriveError) {
    ShackDriveErrorNone = 1, ShackDriveErrorOtherFolder, ShackDriveErrorCannotOpen, ShackDriveErrorCannotWrite,
};

@interface ShackDrive : NSObject
+ (ShackDriveState)stateInGroup:(NSURL *)group;
+ (nullable NSString *)libraryInGroup:(NSURL *)group;   // its id
+ (nullable NSString *)pathInGroup:(NSURL *)group;      // as it was when picked: to show, and for Play's picker to start at
// What the picker gave. MacShack's pick starts afresh and writes the marker if the folder has none; Play's has to be the
// same folder (else ShackDriveErrorOtherFolder).
+ (BOOL)chooseFolder:(NSURL *)folder group:(NSURL *)group play:(BOOL)play error:(NSError **)error;
// The folder where it is now, access held until the process ends or the drive has gone. Blocks, 10 s at most.
+ (nullable NSURL *)openInGroup:(NSURL *)group play:(BOOL)play error:(NSError **)error;
+ (void)close;
@end

NS_ASSUME_NONNULL_END
