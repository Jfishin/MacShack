#import <Foundation/Foundation.h>

@protocol ShackTyped
- (NSUInteger)type;
@end

// The events an app posts to itself (postEvent:atStart:), for the thread that waits for them in nextEventMatchingMask:. A Mac app has one
// such thread; MacShack with Steam has two, steam_osx's and Chromium's, so each has its own queue: with one between them the event that
// ends Chromium's wait could go to steam_osx, and Steam stayed at "Starting Steam…".
id ShackEventTake(unsigned long long mask, BOOL dequeue);              // on the waiting thread; from its first call on it has a queue
BOOL ShackEventPost(id<ShackTyped> event, BOOL atStart, CFRunLoopRef app);   // to the calling thread's queue; from any other thread to
                                                                       // app's, else to the last waiter's. NO: no thread ever waited
