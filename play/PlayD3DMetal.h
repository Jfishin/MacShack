#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// From iOS 27 on, Apple's D3DMetal reserves four areas of 64 MB for every Direct3D 12 command list, and four more when a game
// records into one that the GPU still reads. It writes into them without looking whether it got them. A game made with Unreal
// Engine has hundreds of lists, and iOS gives an app 64 GB of addresses for everything: from here on each area is as large as
// PlayListArea says, with a page after it that can't be written. Call it before D3DMetal is loaded or after; whatever else
// D3DMetal asks for stays as it is.
void PlayD3DMetalWatch(void);

// How large an area is with so many bytes of addresses left: a 4096th of them, 3 MB at least, 64 MB at most.
size_t PlayListArea(uint64_t left);

// The addresses iOS has left for this app, in bytes (MadeiraEngine.m).
uint64_t PlayAddressesLeft(void);

// The command lists there are now, as D3DMetal counts them, and Play's report about them.
unsigned PlayListCount(void);
NSString *PlayListReport(void);

NS_ASSUME_NONNULL_END
