#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// The folders on external drives that Local Games reads games from.
// The player picks each in MacShack, then in MacShack Play: iOS gives each app its own access. Each app's bookmarks, and a
// folder's id (its "library"), are kept in the App Group's drive.plist; the same id is in a marker file in the folder. In both
// apps. drive.plist is the first folder's, as when there was only one, and has the others under `more`: a list from then goes on
// as it is, and an older build still finds the first. Keys it doesn't know stay in it.
typedef NS_ENUM(NSInteger, ShackDriveState) {
    ShackDriveStateHalf,    // in MacShack only
    ShackDriveStateReady,   // in both
};
extern NSString *const ShackDriveMarker;         // the marker's name
extern NSErrorDomain const ShackDriveErrorDomain;
typedef NS_ERROR_ENUM(ShackDriveErrorDomain, ShackDriveError) {
    ShackDriveErrorNone = 1, ShackDriveErrorOtherFolder, ShackDriveErrorCannotOpen, ShackDriveErrorCannotWrite, ShackDriveErrorListed,
};

@interface ShackDriveFolder : NSObject
@property (nonatomic, readonly) NSString *library, *name;
@property (nonatomic, readonly) NSString *path;      // as it was when picked: to show, and for Play's picker to start at
@property (nonatomic, readonly) ShackDriveState state;
@end

// Any thread. A folder whose drive is slow or gone holds up only those who ask for that one.
@interface ShackDrive : NSObject
+ (NSArray<ShackDriveFolder *> *)foldersInGroup:(NSURL *)group;     // looks at no drive
// What the picker gave; its library. MacShack, library nil: one more, with a marker if it has none; not one that is in the list,
// in one of those or around one (ShackDriveErrorListed), so that no game is in two. With a library, and in Play always: that
// folder again (else ShackDriveErrorOtherFolder); after MacShack's pick, Play is asked again.
+ (nullable NSString *)chooseFolder:(NSURL *)folder library:(nullable NSString *)library group:(NSURL *)group play:(BOOL)play error:(NSError **)error;
// The folder where it is now, access held until the process ends or the drive has gone. Blocks, 10 s at most.
+ (nullable NSURL *)openLibrary:(NSString *)library inGroup:(NSURL *)group play:(BOOL)play error:(NSError **)error;
// Out of the list, access given up. Nothing on the drive changes: the marker stays, as another device may use it.
+ (BOOL)removeLibrary:(NSString *)library inGroup:(NSURL *)group error:(NSError **)error;
// The chosen folders that lie right in this one, by their markers: library → name. Reads the drive.
+ (NSDictionary<NSString *, NSString *> *)librariesIn:(NSURL *)folder;
+ (void)close;      // all of them
@end

NS_ASSUME_NONNULL_END
