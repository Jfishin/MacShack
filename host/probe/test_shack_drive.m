// Mac check of the folders on external drives (host/ShackDrive.m): chosen in both apps, their marker files, a drive that comes back
// at another path, one that is missing, another one in its place; several folders, one away, one removed, and the drive.plist from
// when there was one. Opens a small disk image.
//   clang -fobjc-arc -Ihost host/ShackDrive.m host/probe/test_shack_drive.m -framework Foundation -o /tmp/t && /tmp/t
// expect `shack drive ok`. Only the iPad shows what iOS lets each app open.
#import "ShackDrive.h"
#import <objc/runtime.h>

static NSString *gBase;
static dispatch_semaphore_t gHangs;
static void eject(NSString *at) {
    NSTask *t = [NSTask new];
    t.executableURL = [NSURL fileURLWithPath:@"/usr/bin/hdiutil"];
    t.arguments = @[@"detach", @"-force", at];
    t.standardOutput = t.standardError = NSFileHandle.fileHandleWithNullDevice;
    if ([t launchAndReturnError:NULL]) [t waitUntilExit];
}
static void tidyUp(void) {
    for (NSString *at in @[@"mount1", @"mount2"]) eject([gBase stringByAppendingPathComponent:at]);
    [NSFileManager.defaultManager removeItemAtPath:gBase error:NULL];
}
static void Check(BOOL ok, NSString *what) { if (!ok) { fprintf(stderr, "FAIL: %s\n", what.UTF8String); tidyUp(); exit(1); } }
static BOOL hdiutil(NSArray<NSString *> *words) {
    NSTask *t = [NSTask new];
    t.executableURL = [NSURL fileURLWithPath:@"/usr/bin/hdiutil"];
    t.arguments = words;
    t.standardOutput = t.standardError = NSFileHandle.fileHandleWithNullDevice;
    if (![t launchAndReturnError:NULL]) return NO;
    [t waitUntilExit];
    return t.terminationStatus == 0;
}

static NSArray *folders(NSURL *group) { return [[ShackDrive foldersInGroup:group] valueForKey:@"library"]; }
static ShackDriveState state(NSURL *group, NSString *library) {
    for (ShackDriveFolder *one in [ShackDrive foldersInGroup:group]) if ([one.library isEqual:library]) return one.state;
    return -1;
}
static NSDictionary *tree(NSURL *top) {     // every file there, with what is in it
    NSMutableDictionary *all = [NSMutableDictionary dictionary];
    for (NSString *one in [NSFileManager.defaultManager enumeratorAtPath:top.path])
        if (![one.lastPathComponent hasPrefix:@"."]) all[one] = [NSData dataWithContentsOfURL:[top URLByAppendingPathComponent:one]] ?: @"folder";
    return all;
}

int main(void) {
    @autoreleasepool {
        NSFileManager *fm = NSFileManager.defaultManager;
        char real[PATH_MAX];
        gBase = [@(realpath(NSTemporaryDirectory().fileSystemRepresentation, real)) stringByAppendingPathComponent:[@"shack-drive-" stringByAppendingString:NSUUID.UUID.UUIDString]];
        NSURL *(^at)(NSString *) = ^(NSString *path) { return [NSURL fileURLWithPath:[gBase stringByAppendingPathComponent:path] isDirectory:YES]; };
        NSURL *group = at(@"Group"), *other = at(@"Other");
        for (NSURL *one in @[group, other]) [fm createDirectoryAtURL:one withIntermediateDirectories:YES attributes:nil error:NULL];
        NSString *image = [gBase stringByAppendingPathComponent:@"Drive.sparseimage"];
        Check(hdiutil(@[@"create", @"-size", @"50m", @"-type", @"SPARSE", @"-fs", @"ExFAT", @"-volname", @"Drive", image]) &&
              hdiutil(@[@"attach", @"-nobrowse", @"-mountpoint", at(@"mount1").path, image]), @"a disk image");
        NSURL *folder = at(@"mount1/Games");
        [fm createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:NULL];
        NSError *error = nil;

        // Nothing chosen
        Check(folders(group).count == 0 && ![ShackDrive openLibrary:@"x" inGroup:group play:NO error:&error] && error.code == ShackDriveErrorNone, @"nothing chosen");
        Check(![ShackDrive chooseFolder:folder library:@"x" group:group play:YES error:&error] && error.code == ShackDriveErrorNone && ![fm fileExistsAtPath:[folder.path stringByAppendingPathComponent:ShackDriveMarker]],
              @"MacShack Play first: no");

        // A file of that name that is not MacShack's stays
        NSURL *marker = [folder URLByAppendingPathComponent:ShackDriveMarker];
        [@"mine" writeToURL:marker atomically:NO encoding:NSUTF8StringEncoding error:NULL];
        Check(![ShackDrive chooseFolder:folder library:nil group:group play:NO error:&error] && error.code == ShackDriveErrorCannotWrite &&
              [[NSString stringWithContentsOfURL:marker encoding:NSUTF8StringEncoding error:NULL] isEqual:@"mine"] && folders(group).count == 0,
              @"someone else's file is not replaced");
        [fm removeItemAtURL:marker error:NULL];

        // Both apps
        NSString *library = [ShackDrive chooseFolder:folder library:nil group:group play:NO error:&error];
        Check(library && state(group, library) == ShackDriveStateHalf, error.description ?: @"MacShack's pick");
        NSData *text = [NSData dataWithContentsOfURL:marker];
        Check([[NSDictionary dictionaryWithContentsOfURL:marker error:NULL][@"id"] isEqual:library], @"the marker has its id");
        Check(![ShackDrive chooseFolder:other library:library group:group play:YES error:&error] && error.code == ShackDriveErrorOtherFolder && state(group, library) == ShackDriveStateHalf &&
              [fm contentsOfDirectoryAtPath:other.path error:NULL].count == 0, @"another folder in MacShack Play: no, and nothing is written there");
        Check([ShackDrive chooseFolder:folder library:library group:group play:YES error:&error] && state(group, library) == ShackDriveStateReady, error.description ?: @"MacShack Play's pick");
        for (int play = 0; play < 2; play++) {
            [ShackDrive close];
            Check([[ShackDrive openLibrary:library inGroup:group play:play error:&error].path isEqual:folder.path], error.description ?: @"opened again");
        }

        // The list from when there was one folder, as that build wrote it: the same folder, ready, with nothing asked again
        NSURL *plist = [group URLByAppendingPathComponent:@"drive.plist"];
        NSMutableDictionary *old = [[NSDictionary dictionaryWithContentsOfURL:plist error:NULL] mutableCopy];
        Check([[NSSet setWithArray:old.allKeys] isEqual:[NSSet setWithArray:@[@"id", @"path", @"name", @"mac", @"play"]]], old.allKeys.description);
        old[@"name"] = nil;
        [old writeToURL:plist error:NULL];
        NSData *asWritten = [NSData dataWithContentsOfURL:plist];
        [ShackDrive close];
        Check([[ShackDrive foldersInGroup:group].firstObject.name isEqual:@"Games"] && state(group, library) == ShackDriveStateReady &&
              [[ShackDrive openLibrary:library inGroup:group play:NO error:&error].path isEqual:folder.path] && [[NSData dataWithContentsOfURL:plist] isEqual:asWritten],
              error.description ?: @"the old list goes on as it is");

        // Not twice, nor one in another; none of it writes anything
        NSURL *inside = [folder URLByAppendingPathComponent:@"Inside" isDirectory:YES], *around = at(@"mount1");
        [fm createDirectoryAtURL:inside withIntermediateDirectories:YES attributes:nil error:NULL];
        for (NSURL *one in @[folder, inside, around]) {
            NSDictionary *before = tree(around);
            for (int closed = 0; closed < 2; closed++) {
                if (closed) [ShackDrive close];
                Check(![ShackDrive chooseFolder:one library:nil group:group play:NO error:&error] && error.code == ShackDriveErrorListed && [tree(around) isEqual:before] &&
                      [[NSData dataWithContentsOfURL:plist] isEqual:asWritten], [@"in the list, or overlapping: " stringByAppendingString:one.path]);
            }
        }
        NSURL *copied = at(@"Copied/Games");
        [fm createDirectoryAtURL:copied withIntermediateDirectories:YES attributes:nil error:NULL];
        [text writeToURL:[copied URLByAppendingPathComponent:ShackDriveMarker] atomically:NO];
        Check(![ShackDrive chooseFolder:copied library:nil group:group play:NO error:&error] && error.code == ShackDriveErrorListed && folders(group).count == 1, @"a copy with its marker");

        // A second one, on another drive, of the same name; one beside the first whose name starts the same
        NSURL *second = at(@"Second/Games"), *beside = at(@"mount1/Games 2");
        for (NSURL *one in @[second, beside]) [fm createDirectoryAtURL:one withIntermediateDirectories:YES attributes:nil error:NULL];
        NSString *two = [ShackDrive chooseFolder:second library:nil group:group play:NO error:&error];
        Check(two && ![two isEqual:library] && state(group, library) == ShackDriveStateReady && state(group, two) == ShackDriveStateHalf, error.description ?: @"a second folder");
        Check(![ShackDrive chooseFolder:folder library:two group:group play:YES error:&error] && error.code == ShackDriveErrorOtherFolder, @"MacShack Play is given the first for the second");
        Check([ShackDrive chooseFolder:second library:two group:group play:YES error:&error] && state(group, two) == ShackDriveStateReady, error.description);
        NSString *three = [ShackDrive chooseFolder:beside library:nil group:group play:NO error:&error];
        NSArray *all = @[library, two, three ?: @""];
        Check([folders(group) isEqual:all] && [[[ShackDrive foldersInGroup:group] valueForKey:@"name"] isEqual:@[@"Games", @"Games 2", @"Games 2 2"]],
              error.description ?: [[ShackDrive foldersInGroup:group] valueForKey:@"name"]);
        // The older build still finds the first in it
        old = [[NSDictionary dictionaryWithContentsOfURL:plist error:NULL] mutableCopy];
        Check([old[@"id"] isEqual:library] && [old[@"path"] isEqual:folder.path] && [old[@"play"] count] && [old[@"mac"] count], @"the first is where it was");
        // Keys of a later build stay
        old[@"steam"] = @YES;
        [old writeToURL:plist error:NULL];
        Check([[ShackDrive librariesIn:around] isEqual:(@{library: @"Games", three: @"Games 2"})], [[ShackDrive librariesIn:around] description]);
        // One goes: the others and the drive stay as they are
        NSDictionary *before = tree(around);
        Check([ShackDrive removeLibrary:three inGroup:group error:&error] && [folders(group) isEqual:(@[library, two])] && [tree(around) isEqual:before] && before[@"Games 2/MacShack Library.plist"],
              error.description ?: @"removed");
        Check(![ShackDrive openLibrary:three inGroup:group play:NO error:&error] && error.code == ShackDriveErrorNone, @"a removed one is not opened");
        Check([[ShackDrive chooseFolder:beside library:nil group:group play:NO error:&error] isEqual:three] && [ShackDrive removeLibrary:three inGroup:group error:NULL], @"added again: the same id");
        Check([[NSDictionary dictionaryWithContentsOfURL:plist error:NULL][@"steam"] isEqual:@YES], @"an unknown key stays");

        // Unplugged, while open and after
        // The image goes too (a copy, as macOS finds a moved one): it is attached again for a bookmark, which no drive on an iPad is.
        NSString *away = [image stringByAppendingString:@".away"];
        eject(at(@"mount1").path);
        [fm copyItemAtPath:image toPath:away error:NULL];
        [fm removeItemAtPath:image error:NULL];
        Check(![fm fileExistsAtPath:folder.path], @"unplugged");
        Check(![ShackDrive openLibrary:library inGroup:group play:NO error:&error] && error.code == ShackDriveErrorCannotOpen, @"missing while it was open");
        [ShackDrive close];
        Check(![ShackDrive openLibrary:library inGroup:group play:YES error:&error] && error.code == ShackDriveErrorCannotOpen && state(group, library) == ShackDriveStateReady,
              @"missing: said, and the choice stays");

        for (int play = 0; play < 2; play++)
            Check([[ShackDrive openLibrary:two inGroup:group play:play error:&error].path isEqual:second.path], error.description ?: @"the other one is there");

        // Another folder at the same path is not it
        [fm createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:NULL];
        [@{@"id": @"another"} writeToURL:marker error:NULL];
        Check(![ShackDrive openLibrary:library inGroup:group play:NO error:&error] && error.code == ShackDriveErrorCannotOpen, @"another drive in its place");
        [fm removeItemAtURL:at(@"mount1") error:NULL];

        // Back at another path
        [fm moveItemAtPath:away toPath:image error:NULL];
        Check(hdiutil(@[@"attach", @"-nobrowse", @"-mountpoint", at(@"mount2").path, image]), @"plugged in again");
        NSURL *moved = [ShackDrive openLibrary:library inGroup:group play:NO error:&error];
        Check([moved.path isEqual:at(@"mount2/Games").path], error.description ?: moved.path);

        // Chosen again: the same library, its marker untouched, and MacShack Play is asked again
        Check(![ShackDrive chooseFolder:second library:library group:group play:NO error:&error] && error.code == ShackDriveErrorOtherFolder && state(group, library) == ShackDriveStateReady,
              @"another folder for this one");
        Check([[ShackDrive chooseFolder:moved library:library group:group play:NO error:&error] isEqual:library] && [folders(group) isEqual:(@[library, two])] &&
              [[NSData dataWithContentsOfURL:[moved URLByAppendingPathComponent:ShackDriveMarker]] isEqual:text] && state(group, library) == ShackDriveStateHalf && state(group, two) == ShackDriveStateReady,
              error.description ?: @"chosen again");
        // Its marker was deleted: it gets the same id back
        [fm removeItemAtURL:[moved URLByAppendingPathComponent:ShackDriveMarker] error:NULL];
        Check([[ShackDrive chooseFolder:moved library:library group:group play:NO error:&error] isEqual:library] &&
              [[NSDictionary dictionaryWithContentsOfURL:[moved URLByAppendingPathComponent:ShackDriveMarker] error:NULL][@"id"] isEqual:library], error.description ?: @"a new marker");

        // One that hangs is given up after 10 s, and holds up neither the other nor the list
        [ShackDrive close];
        gHangs = dispatch_semaphore_create(0);
        Method begin = class_getInstanceMethod(NSURL.class, @selector(startAccessingSecurityScopedResource));
        IMP usual = method_getImplementation(begin);
        method_setImplementation(begin, imp_implementationWithBlock(^BOOL(NSURL *url) {
            if ([url.path hasPrefix:second.path]) dispatch_semaphore_wait(gHangs, DISPATCH_TIME_FOREVER);
            return ((BOOL (*)(id, SEL))usual)(url, @selector(startAccessingSecurityScopedResource));
        }));
        dispatch_semaphore_t gaveUp = dispatch_semaphore_create(0);
        __block BOOL opened = NO;
        NSDate *start = NSDate.date;
        dispatch_async(dispatch_get_global_queue(0, 0), ^{ opened = [ShackDrive openLibrary:two inGroup:group play:NO error:NULL] != nil; dispatch_semaphore_signal(gaveUp); });
        [NSThread sleepForTimeInterval:0.5];
        Check([ShackDrive openLibrary:library inGroup:group play:NO error:&error] && folders(group).count == 2 && -start.timeIntervalSinceNow < 3, error.description ?: @"held up by the other");
        dispatch_semaphore_wait(gaveUp, DISPATCH_TIME_FOREVER);
        Check(!opened && -start.timeIntervalSinceNow > 9 && -start.timeIntervalSinceNow < 12, @"a folder that hangs");
        method_setImplementation(begin, usual);
        dispatch_semaphore_signal(gHangs);      // the look that was out ends
        [NSThread sleepForTimeInterval:0.5];
        Check([[ShackDrive openLibrary:two inGroup:group play:NO error:&error].path isEqual:second.path], error.description ?: @"back after it hung");

        // The first goes, then the last
        before = tree(moved);
        Check([ShackDrive removeLibrary:library inGroup:group error:&error] && [folders(group) isEqual:@[two]] && state(group, two) == ShackDriveStateReady && [tree(moved) isEqual:before], @"the first removed");
        [ShackDrive close];
        Check([[ShackDrive openLibrary:two inGroup:group play:YES error:&error].path isEqual:second.path], error.description ?: @"the other goes on");
        Check([ShackDrive removeLibrary:two inGroup:group error:&error] && folders(group).count == 0, @"none left");
        [ShackDrive close];
        tidyUp();
        puts("shack drive ok");
    }
    return 0;
}
