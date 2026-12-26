#import "ShackDrive.h"
#import <time.h>

NSString *const ShackDriveMarker = @"MacShack Library.plist";
NSErrorDomain const ShackDriveErrorDomain = @"ShackDrive";

static NSURL *gOpen;           // the folder, access held
static uint64_t gLooking;      // since when a look at the drive has been out (it may hang); 0: none. Under @synchronized(gLock)
static NSObject *gLock;

static BOOL fail(NSError **error, ShackDriveError code, NSString *words) {
    if (error) *error = [NSError errorWithDomain:ShackDriveErrorDomain code:code userInfo:@{NSLocalizedDescriptionKey: words}];
    return NO;
}
static NSURL *recordURL(NSURL *group) { return [group URLByAppendingPathComponent:@"drive.plist"]; }
static NSDictionary *record(NSURL *group) {
    NSDictionary *r = [NSDictionary dictionaryWithContentsOfURL:recordURL(group) error:NULL];
    return [r[@"id"] isKindOfClass:NSString.class] ? r : nil;
}
static NSString *markerID(NSURL *folder) {
    id value = [NSDictionary dictionaryWithContentsOfURL:[folder URLByAppendingPathComponent:ShackDriveMarker] error:NULL][@"id"];
    return [value isKindOfClass:NSString.class] && [value length] ? value : nil;
}

// The first is macOS's withSecurityScope, which iOS's headers leave out: it opened the folder in a new process of either app
// (iPad, 2026-12-26). The second is what iOS documents.
static const struct { NSURLBookmarkCreationOptions make; NSURLBookmarkResolutionOptions open; } kinds[] = {{1 << 11, 1 << 10}, {0, 0}};
enum { kindCount = sizeof kinds / sizeof *kinds };

static NSArray<NSData *> *bookmarks(NSURL *folder) {   // empty data: iOS made none of that kind
    NSMutableArray *all = [NSMutableArray array];
    for (int i = 0; i < kindCount; i++)
        [all addObject:[folder bookmarkDataWithOptions:kinds[i].make includingResourceValuesForKeys:nil relativeToURL:nil error:NULL] ?: NSData.data];
    return all;
}

// Access held, when it is the folder with this id.
static NSURL *resolve(id saved, NSString *library, BOOL *stale) {
    if (![saved isKindOfClass:NSArray.class]) return nil;
    for (int i = 0; i < kindCount && i < (int)[saved count]; i++) {
        if (![saved[i] isKindOfClass:NSData.class] || ![saved[i] length]) continue;
        NSURL *url = [NSURL URLByResolvingBookmarkData:saved[i] options:kinds[i].open relativeToURL:nil bookmarkDataIsStale:stale error:NULL];
        if (!url) continue;
        BOOL scoped = [url startAccessingSecurityScopedResource];
        if ([markerID(url) isEqual:library]) return url;
        if (scoped) [url stopAccessingSecurityScopedResource];
    }
    return nil;
}

@implementation ShackDrive
+ (void)initialize { if (self == ShackDrive.class) gLock = [NSObject new]; }
+ (ShackDriveState)stateInGroup:(NSURL *)group {
    NSDictionary *r = record(group);
    return !r ? ShackDriveStateNone : r[@"play"] ? ShackDriveStateReady : ShackDriveStateHalf;
}
+ (NSString *)libraryInGroup:(NSURL *)group { return record(group)[@"id"]; }
+ (NSString *)pathInGroup:(NSURL *)group { return record(group)[@"path"]; }

+ (void)close {
    @synchronized (self) {
        [gOpen stopAccessingSecurityScopedResource];
        gOpen = nil;
    }
}

+ (BOOL)chooseFolder:(NSURL *)folder group:(NSURL *)group play:(BOOL)play error:(NSError **)error {
    @synchronized (self) {
        BOOL scoped = [folder startAccessingSecurityScopedResource], ok = NO;
        NSString *there = markerID(folder);
        NSURL *marker = [folder URLByAppendingPathComponent:ShackDriveMarker];
        NSMutableDictionary *r = [record(group) mutableCopy];
        if (play) {
            if (!r) fail(error, ShackDriveErrorNone, @"Choose the folder in MacShack first.");
            else if (![there isEqual:r[@"id"]]) fail(error, ShackDriveErrorOtherFolder, @"That is another folder than the one chosen in MacShack.");
            else ok = YES;
        } else if (there) {
            r = [@{@"id": there} mutableCopy];
            ok = YES;
        } else {
            NSString *library = NSUUID.UUID.UUIDString;
            NSDictionary *text = @{@"id": library, @"about": @"MacShack knows this folder of games by this file. Without it, choose the folder in MacShack again."};
            NSData *data = [NSPropertyListSerialization dataWithPropertyList:text format:NSPropertyListXMLFormat_v1_0 options:0 error:NULL];
            NSError *why = nil;
            // Never over a file of that name that is not MacShack's.
            if ([data writeToURL:marker options:NSDataWritingWithoutOverwriting error:&why]) { r = [@{@"id": library} mutableCopy]; ok = YES; }
            else fail(error, ShackDriveErrorCannotWrite, [NSString stringWithFormat:@"MacShack could not add its file “%@” to this folder: %@", ShackDriveMarker, why.localizedDescription]);
        }
        if (ok) {
            if (!play) r[@"path"] = folder.path;
            r[play ? @"play" : @"mac"] = bookmarks(folder);
            NSError *why = nil;
            ok = [r writeToURL:recordURL(group) error:&why];
            if (!ok) fail(error, ShackDriveErrorCannotWrite, [@"The folder could not be remembered: " stringByAppendingString:why.localizedDescription ?: @"?"]);
        }
        if (!ok) { if (scoped) [folder stopAccessingSecurityScopedResource]; return NO; }
        [self close];
        gOpen = folder;
        return YES;
    }
}

+ (NSURL *)openInGroup:(NSURL *)group play:(BOOL)play error:(NSError **)error {
    @synchronized (self) {
        NSDictionary *r = record(group);
        NSString *library = r[@"id"];
        if (!r) { fail(error, ShackDriveErrorNone, @"No folder on an external drive is chosen."); return nil; }
        NSURL *held = gOpen;
        __block NSURL *found = nil;
        __block BOOL stale = NO, over = NO;
        dispatch_semaphore_t done = dispatch_semaphore_create(0);
        uint64_t now = clock_gettime_nsec_np(CLOCK_MONOTONIC);
        BOOL look;
        @synchronized (gLock) {   // one that has hung for 30 s is given up: the drive may be back
            look = !gLooking || now - gLooking > 30 * NSEC_PER_SEC;
            if (look) gLooking = now;
        }
        if (look) {
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{   // iOS may hang here when the drive is gone
                BOOL old = NO;
                NSURL *url = held && [markerID(held) isEqual:library] ? held : nil;
                // Once both apps have been given the folder, either one's bookmark opens it in both.
                url = url ?: resolve(r[play ? @"play" : @"mac"], library, &old) ?: resolve(r[play ? @"mac" : @"play"], library, &old);
                @synchronized (gLock) {
                    if (gLooking == now) gLooking = 0;
                    if (!over) { found = url; stale = old; }
                    else if (url && url != held) [url stopAccessingSecurityScopedResource];   // nobody waits for it any more
                }
                dispatch_semaphore_signal(done);
            });
            dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC));
        }
        @synchronized (gLock) { over = YES; }
        if (!found) { fail(error, ShackDriveErrorCannotOpen, @"The external drive can't be opened."); return nil; }
        if (found != held) { [self close]; gOpen = found; }
        if (stale) {   // iOS asks for new ones; they work without, so a failure says nothing
            NSMutableDictionary *new = [record(group) mutableCopy];
            new[play ? @"play" : @"mac"] = bookmarks(found);
            if ([new[@"id"] isEqual:library]) [new writeToURL:recordURL(group) error:NULL];
        }
        return found;
    }
}
@end
