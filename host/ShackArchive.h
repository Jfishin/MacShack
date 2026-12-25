#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
// A player's own .zip for Local Games. It may be damaged, or made to do harm: nothing lands outside the folder given, and
// a file that did not come out whole is a failure. Each failure is a sentence for the screen. Both calls block.
extern NSString *const ShackArchiveStopped;   // -unpackInto's answer when progress said NO
@interface ShackArchive : NSObject
@property (nonatomic, readonly) NSArray<NSString *> *files;   // where each file will be, `/` between folders, without the Mac's own extras
@property (nonatomic, readonly) NSArray<NSNumber *> *sizes;   // unpacked, one per file; adding them up never overflows
// Reads the list, writes nothing.
+ (nullable instancetype)open:(NSString *)file failure:(NSString *_Nullable *_Nonnull)failure;
// Into dir, a new folder: nil when done. progress gets the bytes written so far, up to 20 times a second and at the end;
// NO stops. After a failure or a stop, what is in dir is the caller's to delete.
- (nullable NSString *)unpackInto:(NSString *)dir progress:(nullable BOOL (^)(int64_t written))progress;
@end
NS_ASSUME_NONNULL_END
