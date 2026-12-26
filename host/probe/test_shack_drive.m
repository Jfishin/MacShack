// Mac check of the folder on an external drive (host/ShackDrive.m): chosen in both apps, its marker file, a drive that comes back
// at another path, one that is missing, and another one in its place. Opens a small disk image.
//   clang -fobjc-arc -Ihost host/ShackDrive.m host/probe/test_shack_drive.m -framework Foundation -o /tmp/t && /tmp/t
// expect `shack drive ok`. Only the iPad shows what iOS lets each app open.
#import "ShackDrive.h"

static NSString *gBase;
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
        Check([ShackDrive stateInGroup:group] == ShackDriveStateNone && ![ShackDrive openInGroup:group play:NO error:&error] && error.code == ShackDriveErrorNone, @"nothing chosen");
        Check(![ShackDrive chooseFolder:folder group:group play:YES error:&error] && error.code == ShackDriveErrorNone && ![fm fileExistsAtPath:[folder.path stringByAppendingPathComponent:ShackDriveMarker]],
              @"MacShack Play first: no");

        // A file of that name that is not MacShack's stays
        NSURL *marker = [folder URLByAppendingPathComponent:ShackDriveMarker];
        [@"mine" writeToURL:marker atomically:NO encoding:NSUTF8StringEncoding error:NULL];
        Check(![ShackDrive chooseFolder:folder group:group play:NO error:&error] && error.code == ShackDriveErrorCannotWrite &&
              [[NSString stringWithContentsOfURL:marker encoding:NSUTF8StringEncoding error:NULL] isEqual:@"mine"] && [ShackDrive stateInGroup:group] == ShackDriveStateNone,
              @"someone else's file is not replaced");
        [fm removeItemAtURL:marker error:NULL];

        // Both apps
        Check([ShackDrive chooseFolder:folder group:group play:NO error:&error] && [ShackDrive stateInGroup:group] == ShackDriveStateHalf, error.description ?: @"MacShack's pick");
        NSString *library = [ShackDrive libraryInGroup:group];
        NSData *text = [NSData dataWithContentsOfURL:marker];
        Check([[NSDictionary dictionaryWithContentsOfURL:marker error:NULL][@"id"] isEqual:library], @"the marker has its id");
        Check(![ShackDrive chooseFolder:other group:group play:YES error:&error] && error.code == ShackDriveErrorOtherFolder && [ShackDrive stateInGroup:group] == ShackDriveStateHalf &&
              [fm contentsOfDirectoryAtPath:other.path error:NULL].count == 0, @"another folder in MacShack Play: no, and nothing is written there");
        Check([ShackDrive chooseFolder:folder group:group play:YES error:&error] && [ShackDrive stateInGroup:group] == ShackDriveStateReady, error.description ?: @"MacShack Play's pick");
        for (int play = 0; play < 2; play++) {
            [ShackDrive close];
            Check([[ShackDrive openInGroup:group play:play error:&error].path isEqual:folder.path], error.description ?: @"opened again");
        }

        // Unplugged, while open and after
        // The image goes too (a copy, as macOS finds a moved one): it is attached again for a bookmark, which no drive on an iPad is.
        NSString *away = [image stringByAppendingString:@".away"];
        eject(at(@"mount1").path);
        [fm copyItemAtPath:image toPath:away error:NULL];
        [fm removeItemAtPath:image error:NULL];
        Check(![fm fileExistsAtPath:folder.path], @"unplugged");
        Check(![ShackDrive openInGroup:group play:NO error:&error] && error.code == ShackDriveErrorCannotOpen, @"missing while it was open");
        [ShackDrive close];
        Check(![ShackDrive openInGroup:group play:YES error:&error] && error.code == ShackDriveErrorCannotOpen && [ShackDrive stateInGroup:group] == ShackDriveStateReady,
              @"missing: said, and the choice stays");

        // Another folder at the same path is not it
        [fm createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:NULL];
        [@{@"id": @"another"} writeToURL:marker error:NULL];
        Check(![ShackDrive openInGroup:group play:NO error:&error] && error.code == ShackDriveErrorCannotOpen, @"another drive in its place");
        [fm removeItemAtURL:at(@"mount1") error:NULL];

        // Back at another path
        [fm moveItemAtPath:away toPath:image error:NULL];
        Check(hdiutil(@[@"attach", @"-nobrowse", @"-mountpoint", at(@"mount2").path, image]), @"plugged in again");
        NSURL *moved = [ShackDrive openInGroup:group play:NO error:&error];
        Check([moved.path isEqual:at(@"mount2/Games").path], error.description ?: moved.path);

        // Chosen again: the same library, its marker untouched, and MacShack Play is asked again
        Check([ShackDrive chooseFolder:moved group:group play:NO error:&error] && [[ShackDrive libraryInGroup:group] isEqual:library] &&
              [[NSData dataWithContentsOfURL:[moved URLByAppendingPathComponent:ShackDriveMarker]] isEqual:text] && [ShackDrive stateInGroup:group] == ShackDriveStateHalf,
              error.description ?: @"chosen again");
        [ShackDrive close];
        tidyUp();
        puts("shack drive ok");
    }
    return 0;
}
