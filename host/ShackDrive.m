#import "ShackDrive.h"
#import <time.h>

NSString *const ShackDriveMarker = @"MacShack Library.plist";
NSErrorDomain const ShackDriveErrorDomain = @"ShackDrive";

// By library. Under @synchronized(gLock), which nobody holds while a drive is looked at.
static NSMutableDictionary<NSString *, NSURL *> *gOpen;         // access held
static NSMutableDictionary<NSString *, NSNumber *> *gLooking;   // since when a look has been out (it may hang)
static NSMutableDictionary<NSString *, NSObject *> *gTurns;     // one look at a folder at a time
static NSObject *gLock, *gFile;                                 // gFile: drive.plist is being changed

static BOOL fail(NSError **error, ShackDriveError code, NSString *words) {
    if (error) *error = [NSError errorWithDomain:ShackDriveErrorDomain code:code userInfo:@{NSLocalizedDescriptionKey: words}];
    return NO;
}
static NSURL *recordURL(NSURL *group) { return [group URLByAppendingPathComponent:@"drive.plist"]; }
static BOOL isFolder(id r) { return [r isKindOfClass:NSDictionary.class] && [r[@"id"] isKindOfClass:NSString.class] && [r[@"id"] length]; }
static NSArray<NSDictionary *> *records(NSURL *group) {
    NSDictionary *first = [NSDictionary dictionaryWithContentsOfURL:recordURL(group) error:NULL];
    if (!isFolder(first)) return @[];
    NSMutableDictionary *alone = [first mutableCopy];
    alone[@"more"] = nil;
    NSMutableArray *all = [NSMutableArray arrayWithObject:alone];
    if ([first[@"more"] isKindOfClass:NSArray.class]) for (id r in first[@"more"]) if (isFolder(r)) [all addObject:r];
    return all;
}
static NSDictionary *record(NSURL *group, NSString *library) {
    for (NSDictionary *r in records(group)) if ([r[@"id"] isEqual:library]) return r;
    return nil;
}
// The one folder changed, or added as the last; change gives nil: it goes. Read again first: the other app writes here, too.
static BOOL save(NSURL *group, NSString *library, NSDictionary *(^change)(NSMutableDictionary *r), NSError **error) {
    @synchronized (gFile) {
        NSMutableArray<NSDictionary *> *all = [records(group) mutableCopy];
        NSUInteger at = [all indexOfObjectPassingTest:^BOOL(NSDictionary *r, NSUInteger i, BOOL *stop) { return [r[@"id"] isEqual:library]; }];
        NSDictionary *new = change(at == NSNotFound ? [@{@"id": library} mutableCopy] : [all[at] mutableCopy]);
        if (!new && at == NSNotFound) return YES;
        if (at != NSNotFound) [all removeObjectAtIndex:at];
        if (new) [all insertObject:new atIndex:MIN(at, all.count)];
        if (!all.count) return ![NSFileManager.defaultManager fileExistsAtPath:recordURL(group).path] || [NSFileManager.defaultManager removeItemAtURL:recordURL(group) error:error];
        NSMutableDictionary *first = [all[0] mutableCopy];
        if (all.count > 1) first[@"more"] = [all subarrayWithRange:NSMakeRange(1, all.count - 1)];
        return [first writeToURL:recordURL(group) error:error];
    }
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

static NSURL *held(NSString *library) { @synchronized (gLock) { return gOpen[library]; } }
static void hold(NSString *library, NSURL *url) {
    NSURL *old;
    @synchronized (gLock) { old = gOpen[library]; gOpen[library] = url; }
    if (old != url) [old stopAccessingSecurityScopedResource];
}
static NSString *plain(NSString *path) {
    return [path hasPrefix:@"/private/"] ? [path substringFromIndex:8] : path;
}

@interface ShackDriveFolder ()
@property (nonatomic) NSString *library, *name, *path;
@property (nonatomic) ShackDriveState state;
@end
@implementation ShackDriveFolder
@end

@implementation ShackDrive
+ (void)initialize {
    if (self != ShackDrive.class) return;
    gLock = [NSObject new];
    gFile = [NSObject new];
    gOpen = [NSMutableDictionary dictionary];
    gLooking = [NSMutableDictionary dictionary];
    gTurns = [NSMutableDictionary dictionary];
}
+ (NSArray<ShackDriveFolder *> *)foldersInGroup:(NSURL *)group {
    NSMutableArray *all = [NSMutableArray array];
    for (NSDictionary *r in records(group)) {
        ShackDriveFolder *one = [ShackDriveFolder new];
        one.library = r[@"id"];
        one.path = [r[@"path"] isKindOfClass:NSString.class] ? r[@"path"] : @"";
        one.name = [r[@"name"] isKindOfClass:NSString.class] ? r[@"name"] : one.path.lastPathComponent;
        one.state = r[@"play"] ? ShackDriveStateReady : ShackDriveStateHalf;
        [all addObject:one];
    }
    return all;
}

+ (NSDictionary<NSString *, NSString *> *)librariesIn:(NSURL *)folder {
    NSMutableDictionary *all = [NSMutableDictionary dictionary];
    for (NSURL *one in [NSFileManager.defaultManager contentsOfDirectoryAtURL:folder includingPropertiesForKeys:nil options:NSDirectoryEnumerationSkipsHiddenFiles error:NULL]) {
        NSString *library = markerID(one);
        if (library) all[library] = one.lastPathComponent;
    }
    return all;
}

+ (void)close {
    NSArray *all;
    @synchronized (gLock) { all = gOpen.allKeys; }
    for (NSString *library in all) hold(library, nil);
}

+ (BOOL)removeLibrary:(NSString *)library inGroup:(NSURL *)group error:(NSError **)error {
    if (!save(group, library, ^NSDictionary *(NSMutableDictionary *r) { return nil; }, error)) return NO;
    hold(library, nil);
    return YES;
}

// “Games” on two drives: the second is “Games 2”.
static NSString *freeName(NSString *name, NSString *library, NSURL *group) {
    NSMutableSet *taken = [NSMutableSet set];
    for (ShackDriveFolder *one in [ShackDrive foldersInGroup:group]) if (![one.library isEqual:library]) [taken addObject:one.name];
    NSString *free = name;
    for (int n = 2; [taken containsObject:free]; n++) free = [NSString stringWithFormat:@"%@ %d", name, n];
    return free;
}

// Why this folder can't be one of the list beside the others; nil: it can.
static NSString *overlap(NSURL *folder, NSString *library, NSURL *group) {
    NSString *path = plain(folder.URLByResolvingSymlinksInPath.path);
    NSArray<ShackDriveFolder *> *all = [ShackDrive foldersInGroup:group];
    NSMutableDictionary<NSString *, NSString *> *places = [NSMutableDictionary dictionary];
    dispatch_apply(all.count, DISPATCH_APPLY_AUTO, ^(size_t i) {   // at once: slow ones take 10 s together, not each
        if ([all[i].library isEqual:library]) return;
        NSURL *now = [ShackDrive openLibrary:all[i].library inGroup:group play:NO error:NULL];
        // Where it was, for one that can't be opened. No word to a drive that may hang.
        NSString *its = plain(now ? now.URLByResolvingSymlinksInPath.path : all[i].path);
        @synchronized (places) { places[all[i].library] = its; }
    });
    for (ShackDriveFolder *one in all) {
        NSString *its = places[one.library];
        if (!its.length) continue;
        if ([path isEqual:its]) return [NSString stringWithFormat:@"“%@” is in the list already.", one.name];
        if ([path hasPrefix:[its stringByAppendingString:@"/"]])
            return [NSString stringWithFormat:@"This folder is inside “%@”, which is in the list already: its games can be played from there.", one.name];
        if ([its hasPrefix:[path stringByAppendingString:@"/"]])
            return [NSString stringWithFormat:@"“%@”, which is in the list already, is inside this folder. Remove “%@” from the list first, or choose another folder.", one.name, one.name];
    }
    return nil;
}

+ (NSString *)chooseFolder:(NSURL *)folder library:(NSString *)library group:(NSURL *)group play:(BOOL)play error:(NSError **)error {
    BOOL scoped = [folder startAccessingSecurityScopedResource], ok = NO, mark = NO;
    NSString *there = markerID(folder), *why = nil;
    NSDictionary *r = library ? record(group, library) : nil;
    NSString *known = [r[@"name"] ?: r[@"path"] lastPathComponent];
    if (library || play) {
        // Its marker may have been deleted: then the name tells.
        mark = !play && !there && r && [folder.lastPathComponent isEqual:[r[@"path"] lastPathComponent]];
        if (!r) fail(error, ShackDriveErrorNone, @"Choose the folder in MacShack first.");
        else if (!mark && ![there isEqual:library])
            fail(error, ShackDriveErrorOtherFolder, play ? @"That is another folder than the one chosen in MacShack."
                 : [NSString stringWithFormat:@"That is another folder than “%@”. To use it as well, tap Add Folder.", known]);
        else ok = YES;
    } else if (there && (r = record(group, there))) {
        fail(error, ShackDriveErrorListed, [NSString stringWithFormat:@"“%@” is in the list already. If MacShack can't open it any more, use Choose Again there. If this folder is a copy of it, "
                                            "delete the copy's file “%@” with a computer first.", [r[@"name"] ?: r[@"path"] lastPathComponent], ShackDriveMarker]);
    } else ok = mark = YES;
    if (ok && !play && (why = overlap(folder, library, group))) ok = fail(error, ShackDriveErrorListed, why);
    library = library ?: there ?: NSUUID.UUID.UUIDString;
    if (ok && mark && !there) {
        NSDictionary *text = @{@"id": library, @"about": @"MacShack knows this folder of games by this file. Without it, choose the folder in MacShack again."};
        NSData *data = [NSPropertyListSerialization dataWithPropertyList:text format:NSPropertyListXMLFormat_v1_0 options:0 error:NULL];
        NSError *no = nil;
        // Never over a file of that name that is not MacShack's.
        if (![data writeToURL:[folder URLByAppendingPathComponent:ShackDriveMarker] options:NSDataWritingWithoutOverwriting error:&no])
            ok = fail(error, ShackDriveErrorCannotWrite, [NSString stringWithFormat:@"MacShack could not add its file “%@” to this folder: %@", ShackDriveMarker, no.localizedDescription]);
    }
    if (ok) {
        NSArray *mine = bookmarks(folder);
        NSError *no = nil;
        ok = save(group, library, ^NSDictionary *(NSMutableDictionary *r) {
            if (!play) { r[@"path"] = folder.path; r[@"name"] = r[@"name"] ?: freeName(folder.lastPathComponent, library, group); r[@"play"] = nil; }
            r[play ? @"play" : @"mac"] = mine;
            return r;
        }, &no);
        if (!ok) fail(error, ShackDriveErrorCannotWrite, [@"The folder could not be remembered: " stringByAppendingString:no.localizedDescription ?: @"?"]);
    }
    if (!ok) { if (scoped) [folder stopAccessingSecurityScopedResource]; return nil; }
    hold(library, folder);
    return library;
}

+ (NSURL *)openLibrary:(NSString *)library inGroup:(NSURL *)group play:(BOOL)play error:(NSError **)error {
    NSObject *turn;
    @synchronized (gLock) { turn = gTurns[library] ?: (gTurns[library] = [NSObject new]); }
    @synchronized (turn) {
        NSDictionary *r = record(group, library);
        if (!r) { fail(error, ShackDriveErrorNone, @"This folder is not in the list in Settings > External Drive."); return nil; }
        NSURL *before = held(library);
        __block NSURL *found = nil;
        __block BOOL stale = NO, over = NO;
        dispatch_semaphore_t done = dispatch_semaphore_create(0);
        uint64_t now = clock_gettime_nsec_np(CLOCK_MONOTONIC);
        BOOL look;
        @synchronized (gLock) {   // one that has hung for 30 s is given up: the drive may be back
            look = !gLooking[library] || now - gLooking[library].unsignedLongLongValue > 30 * NSEC_PER_SEC;
            if (look) gLooking[library] = @(now);
        }
        if (look) {
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{   // iOS may hang here when the drive is gone
                BOOL old = NO;
                NSURL *url = before && [markerID(before) isEqual:library] ? before : nil;
                // Once both apps have been given the folder, either one's bookmark opens it in both.
                url = url ?: resolve(r[play ? @"play" : @"mac"], library, &old) ?: resolve(r[play ? @"mac" : @"play"], library, &old);
                @synchronized (gLock) {
                    if (gLooking[library].unsignedLongLongValue == now) gLooking[library] = nil;
                    if (!over) { found = url; stale = old; }
                    else if (url && url != before) [url stopAccessingSecurityScopedResource];   // nobody waits for it any more
                }
                dispatch_semaphore_signal(done);
            });
            dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC));
        }
        @synchronized (gLock) { over = YES; }
        if (!found) { fail(error, ShackDriveErrorCannotOpen, @"The external drive can't be opened."); return nil; }
        if (!record(group, library)) {   // removed meanwhile
            if (found != held(library)) [found stopAccessingSecurityScopedResource];
            fail(error, ShackDriveErrorNone, @"This folder is not in the list any more.");
            return nil;
        }
        if (found != before) hold(library, found);
        if (stale) {   // iOS asks for new ones; they work without, so a failure says nothing
            NSArray *mine = bookmarks(found);
            save(group, library, ^NSDictionary *(NSMutableDictionary *r) { if (r[@"path"]) r[play ? @"play" : @"mac"] = mine; return r[@"path"] ? r : nil; }, NULL);
        }
        return found;
    }
}
@end
