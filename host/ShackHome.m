#import "ShackHome.h"
#import "ShackMask.h"
#import "ShackPlay.h"
#include <errno.h>
#include <stdio.h>

// MacShack's bundle id (in Play too), read at load: once a game's hooks are in, mainBundle answers
// for the game.
static NSString *gHostID;
__attribute__((constructor)) static void captureHostID(void) {
    NSString *mine = NSBundle.mainBundle.bundleIdentifier;   // none in a Mac test program
    gHostID = mine ? ShackPlayMacShackID(mine) : nil;
}

// A free name for an item set aside in folder: "<name> (set aside <date and time>)", then " 2", " 3"... (a rename onto a
// taken name would replace a file there).
static NSString *asideName(NSString *folder, NSString *name) {
    NSDateFormatter *f = [NSDateFormatter new];
    f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    f.dateFormat = @"yyyy-MM-dd HHmmss";
    NSString *base = [NSString stringWithFormat:@"%@ (set aside %@)", name, [f stringFromDate:NSDate.date]], *aside = base;
    for (int n = 2; [NSFileManager.defaultManager attributesOfItemAtPath:[folder stringByAppendingPathComponent:aside] error:NULL]; n++)
        aside = [NSString stringWithFormat:@"%@ %d", base, n];
    return [folder stringByAppendingPathComponent:aside];
}

// A move that stopped: what already moved stays reachable from the container through a link each (the next start drops
// those links as leading into the home and moves the rest).
static NSString *stopped(NSString *mine, NSString *shared, NSArray<NSString *> *moved, NSString *why) {
    for (NSString *name in moved)
        [NSFileManager.defaultManager createSymbolicLinkAtPath:[mine stringByAppendingPathComponent:name] withDestinationPath:[shared stringByAppendingPathComponent:name] error:NULL];
    return moved.count ? [NSString stringWithFormat:@"%@; moved so far (linked back): %@", why, [moved componentsJoinedByString:@", "]] : why;
}

// One folder, mine, into shared (folder names it in the report). ponytail: clashes are settled per top-level entry (a
// game's whole folder), not merged file by file.
static NSString *linkFolder(NSString *mine, NSString *shared, NSString *folder) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSError *e = nil;
    if (![fm createDirectoryAtPath:shared withIntermediateDirectories:YES attributes:nil error:&e])
        return [NSString stringWithFormat:@"%@: FAILED, no shared folder: %@", folder, e.localizedDescription];
    NSString *type = [fm attributesOfItemAtPath:mine error:NULL].fileType;
    if ([type isEqualToString:NSFileTypeSymbolicLink]) {
        NSString *to = [fm destinationOfSymbolicLinkAtPath:mine error:NULL];
        if ([to isEqualToString:shared]) return [folder stringByAppendingString:@": linked"];
        [fm removeItemAtPath:mine error:NULL];   // the link only
        BOOL ok = [fm createSymbolicLinkAtPath:mine withDestinationPath:shared error:&e];
        return [NSString stringWithFormat:@"%@: %@ (was %@)", folder, ok ? @"link pointed at the shared home again" : [@"FAILED to re-point: " stringByAppendingString:e.localizedDescription], to];
    }
    NSMutableArray<NSString *> *moved = [NSMutableArray array], *setAside = [NSMutableArray array];
    if (type) {   // a real folder: its entries move
        for (NSString *name in [[fm contentsOfDirectoryAtPath:mine error:NULL] sortedArrayUsingSelector:@selector(compare:)]) {
            NSString *from = [mine stringByAppendingPathComponent:name], *to = [shared stringByAppendingPathComponent:name];
            if ([[fm attributesOfItemAtPath:from error:NULL].fileType isEqualToString:NSFileTypeSymbolicLink] &&
                [[fm destinationOfSymbolicLinkAtPath:from error:NULL] hasPrefix:shared]) {   // already leads there (a stopped move's)
                [fm removeItemAtPath:from error:NULL];
                continue;
            }
            if ([fm fileExistsAtPath:to] || [fm attributesOfItemAtPath:to error:NULL]) {
                NSString *aside = asideName(shared, name);
                if (rename(to.fileSystemRepresentation, aside.fileSystemRepresentation))
                    return stopped(mine, shared, moved, [NSString stringWithFormat:@"%@: rename refused (%s) setting aside %@", folder, strerror(errno), name]);
                [setAside addObject:name];
            }
            if (rename(from.fileSystemRepresentation, to.fileSystemRepresentation))
                return stopped(mine, shared, moved, [NSString stringWithFormat:@"%@: rename refused (%s) for %@: left in the container", folder, strerror(errno), name]);
            [moved addObject:name];
        }
        if (rmdir(mine.fileSystemRepresentation))
            return stopped(mine, shared, moved, [NSString stringWithFormat:@"%@: FAILED, folder not empty after the move (%s)", folder, strerror(errno)]);
    } else {
        [fm createDirectoryAtPath:mine.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:NULL];
    }
    if (![fm createSymbolicLinkAtPath:mine withDestinationPath:shared error:&e]) {
        [fm createDirectoryAtPath:mine withIntermediateDirectories:YES attributes:nil error:NULL];   // the folder back, its entries linked
        return stopped(mine, shared, moved, [NSString stringWithFormat:@"%@: FAILED to link: %@", folder, e.localizedDescription]);
    }
    return [NSString stringWithFormat:@"%@: moved %lu (%@)%@, linked", folder, (unsigned long)moved.count, [moved componentsJoinedByString:@", "],
            setAside.count ? [NSString stringWithFormat:@"; set aside from the shared home: %@", [setAside componentsJoinedByString:@", "]] : @""];
}

NSString *ShackHomeLink(NSString *container, NSString *home, NSArray<NSString *> *folders) {
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    for (NSString *folder in folders)
        [lines addObject:linkFolder([container stringByAppendingPathComponent:folder], [home stringByAppendingPathComponent:folder], folder)];
    return [lines componentsJoinedByString:@"\n"];
}

NSString *ShackWineProfileLinks(NSString *profile) {
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    for (NSArray<NSString *> *names in @[@[@"Local Settings/Application Data", @"AppData/Local"], @[@"My Documents", @"Documents"],
                                         @[@"Application Data", @"AppData/Roaming"]])
        [lines addObject:linkFolder([profile stringByAppendingPathComponent:names[0]], [profile stringByAppendingPathComponent:names[1]], names[0])];
    return [lines componentsJoinedByString:@"; "];
}

NSString *ShackWineVCRuntime(NSString *prefix) {
    NSString *reg = [prefix stringByAppendingPathComponent:@"system.reg"];
    NSString *text = [NSString stringWithContentsOfFile:reg encoding:NSUTF8StringEncoding error:NULL];
    if (!text) return @"VC++ runtime entries: no system.reg yet";
    NSString *const version = @"14.51.36247";   // Madeira 0.3.23's newest, as its wine.inf has it; test_engine_symbols.sh compares
    NSArray<NSString *> *part = [version componentsSeparatedByString:@"."];
    NSMutableString *add = [NSMutableString string];
    for (NSString *view in @[@"", @"Wow6432Node\\\\"])
        for (NSString *arch in @[@"x64", @"arm64"]) {
            NSString *key = [NSString stringWithFormat:@"[Software\\\\%@Microsoft\\\\VisualStudio\\\\14.0\\\\VC\\\\Runtimes\\\\%@]", view, arch];
            // The last entry counts: Wine's server reads the file from the top.
            NSUInteger at = NSMaxRange([text rangeOfString:key options:NSBackwardsSearch | NSCaseInsensitiveSearch]);
            if (at < text.length) {
                NSUInteger end = MIN([text rangeOfString:@"\n[" options:0 range:NSMakeRange(at, text.length - at)].location, text.length);
                NSRange has = [text rangeOfString:@"(?<=\"Version\"=\"v?)[0-9.]+" options:NSRegularExpressionSearch range:NSMakeRange(at, end - at)];
                if (has.length && [[text substringWithRange:has] compare:version options:NSNumericSearch] != NSOrderedAscending) continue;
            }
            [add appendFormat:@"\n%@\n\"Bld\"=dword:%08x\n\"Installed\"=dword:00000001\n\"Major\"=dword:%08x\n\"Minor\"=dword:%08x\n"
                               "\"Rbld\"=dword:00000000\n\"Version\"=\"v%@.00\"\n", key, part[2].intValue, part[0].intValue, part[1].intValue, version];
        }
    if (!add.length) return @"VC++ runtime entries: present";
    NSFileHandle *file = [NSFileHandle fileHandleForWritingAtPath:reg];
    if (![file seekToEndReturningOffset:NULL error:NULL] || ![file writeData:[add dataUsingEncoding:NSUTF8StringEncoding] error:NULL])
        return @"VC++ runtime entries: FAILED to write system.reg";
    [file closeAndReturnError:NULL];
    return @"VC++ runtime entries: added";
}

NSString *ShackWineXboxPad(NSString *prefix) {
    NSString *reg = [prefix stringByAppendingPathComponent:@"system.reg"];
    NSString *text = [NSString stringWithContentsOfFile:reg encoding:NSUTF8StringEncoding error:NULL];
    if (!text) return @"DirectInput pad's Xbox entry: no system.reg yet";
    // The vendor and product of Madeira's DirectInput pad (dinput's joystick_ios.c; test_engine_symbols.sh compares).
    NSString *const key = @"[System\\\\ControlSet001\\\\Enum\\\\HID\\\\VID_1209&PID_4D47&IG_00\\\\0&0000&0&0&0]";
    if ([text rangeOfString:key options:NSCaseInsensitiveSearch].length) return @"DirectInput pad's Xbox entry: present";
    NSString *add = [NSString stringWithFormat:@"\n%@\n\"Class\"=\"HIDClass\"\n\"ClassGUID\"=\"{745A17A0-74D3-11D0-B6FE-00A0C90F57DA}\"\n"
                                                "\"DeviceDesc\"=\"HID-compliant game controller\"\n", key];
    NSFileHandle *file = [NSFileHandle fileHandleForWritingAtPath:reg];
    if (![file seekToEndReturningOffset:NULL error:NULL] || ![file writeData:[add dataUsingEncoding:NSUTF8StringEncoding] error:NULL])
        return @"DirectInput pad's Xbox entry: FAILED to write system.reg";
    [file closeAndReturnError:NULL];
    return @"DirectInput pad's Xbox entry: added";
}

NSString *ShackHomeGroup(void) {
    return gHostID ? [NSFileManager.defaultManager containerURLForSecurityApplicationGroupIdentifier:[@"group." stringByAppendingString:gHostID]].path : nil;
}

NSString *ShackHomeEnsure(void) {
    NSString *group = ShackHomeGroup();
    if (!group) return @"shared home: no App Group container";
    NSString *report = ShackHomeLink(NSHomeDirectory(), [group stringByAppendingPathComponent:@"Home"], @[@"Library/Application Support", @"Library/Logs"]);
    NSString *imported = ShackHomeImport([NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES)[0]
                                          stringByAppendingPathComponent:@"HomeImport"], [group stringByAppendingPathComponent:@"Home"]);
    if (imported.length) report = [report stringByAppendingFormat:@"\n%@", imported];
    NSString *logs = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES)[0] stringByAppendingPathComponent:@"Logs"];
    [NSFileManager.defaultManager createDirectoryAtPath:logs withIntermediateDirectories:YES attributes:nil error:NULL];
    NSString *path = [logs stringByAppendingPathComponent:@"shared-home.txt"];
    NSString *line = [NSString stringWithFormat:@"%@  %@ %@\n", NSDate.date, NSBundle.mainBundle.bundleIdentifier,
                      [report stringByReplacingOccurrencesOfString:@"\n" withString:@" | "]];
    NSFileHandle *file = [NSFileHandle fileHandleForWritingAtPath:path];
    if (file) { [file seekToEndOfFile]; [file writeData:[line dataUsingEncoding:NSUTF8StringEncoding]]; [file closeFile]; }
    else [line writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    NSLog(@"[MacShack] shared home: %@", report);
    return report;
}

static NSDate *modified(NSString *path) { return [NSFileManager.defaultManager attributesOfItemAtPath:path error:NULL].fileModificationDate; }
// a later than b: a date copied onto a file comes back a fraction of a microsecond off, so 10 ms or less is the same time.
static BOOL later(NSDate *a, NSDate *b) { return a && (!b || [a timeIntervalSinceDate:b] > 0.01); }

static BOOL writePlist(id value, NSString *path) {
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:value format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
    return data && [data writeToFile:path options:NSDataWritingAtomic error:NULL];
}

NSString *ShackPrefsSync(NSString *localPrefs, NSString *sharedPrefs, NSString *syncedPrefs, NSArray<NSString *> *skipPrefixes) {
    NSFileManager *fm = NSFileManager.defaultManager;
    for (NSString *folder in @[sharedPrefs, syncedPrefs]) [fm createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:NULL];
    NSMutableSet<NSString *> *domains = [NSMutableSet set];
    for (NSString *folder in @[localPrefs, sharedPrefs, syncedPrefs])
        for (NSString *name in [fm contentsOfDirectoryAtPath:folder error:NULL])
            if ([name.pathExtension isEqualToString:@"plist"]) [domains addObject:name.stringByDeletingPathExtension];
    int in = 0, out = 0;
    for (NSString *domain in domains) {
        BOOL skip = NO;
        for (NSString *prefix in skipPrefixes) skip |= [domain hasPrefix:prefix];
        if (skip) continue;
        NSString *file = [domain stringByAppendingPathExtension:@"plist"];
        NSString *localFile = [localPrefs stringByAppendingPathComponent:file], *sharedFile = [sharedPrefs stringByAppendingPathComponent:file];
        NSString *syncedFile = [syncedPrefs stringByAppendingPathComponent:file];
        CFStringRef app = (__bridge CFStringRef)domain;
        CFArrayRef keys = CFPreferencesCopyKeyList(app, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
        NSDictionary *mine = keys ? CFBridgingRelease(CFPreferencesCopyMultiple(keys, app, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)) : @{};
        if (keys) CFRelease(keys);
        NSDictionary *theirs = [NSDictionary dictionaryWithContentsOfFile:sharedFile];   // nil: not shared yet
        NSDictionary *base = [NSDictionary dictionaryWithContentsOfFile:syncedFile] ?: @{};   // what this app last synced
        if ([theirs isEqual:mine]) { if (![base isEqual:mine]) writePlist(mine, syncedFile); continue; }
        if (!theirs && !mine.count) continue;
        BOOL mineChanged = ![mine isEqual:base], theirsChanged = theirs && ![theirs isEqual:base];
        if (theirsChanged && (!mineChanged || later(modified(sharedFile), modified(localFile)))) {
            NSMutableArray<NSString *> *gone = [NSMutableArray array];   // deleted on the other side
            for (NSString *key in mine) if (!theirs[key]) [gone addObject:key];
            CFPreferencesSetMultiple((__bridge CFDictionaryRef)theirs, (__bridge CFArrayRef)gone, app, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
            CFPreferencesAppSynchronize(app);
            writePlist(theirs, syncedFile);
            in++;
        } else if (mineChanged || !theirs) {
            if (!writePlist(mine, sharedFile)) continue;
            writePlist(mine, syncedFile);
            out++;
        }
    }
    return [NSString stringWithFormat:@"settings: %d in, %d out", in, out];
}

// ShackHomePrefsSync runs at a game's end too, after its hooks made mainBundle the game's: gHostID, read at load,
// still names MacShack's own domains to skip.
NSString *ShackHomePrefsSync(void) {
    NSString *group = ShackHomeGroup();
    if (!group) return @"settings: no App Group container";
    NSString *report = ShackPrefsSync([NSHomeDirectory() stringByAppendingPathComponent:@"Library/Preferences"],
                                      [group stringByAppendingPathComponent:@"Home/Library/Preferences"],
                                      [NSHomeDirectory() stringByAppendingPathComponent:@"Library/ShackPrefsSync"],   // this app's own
                                      @[@"com.apple.", gHostID ?: @"-", @"com.valvesoftware.", @"org.chromium.", @".GlobalPreferences", @"group."]);
    NSLog(@"[MacShack] %@", report);
    return report;
}

BOOL ShackHomeCopyLogMasked(NSString *from, NSString *to) {
    NSData *data = [NSData dataWithContentsOfFile:from];
    if (!data) return NO;
    NSStringEncoding encoding = NSUTF8StringEncoding;
    NSString *text = [[NSString alloc] initWithData:data encoding:encoding];
    if (!text) text = [[NSString alloc] initWithData:data encoding:(encoding = NSISOLatin1StringEncoding)];
    return [[ShackMaskSecrets(text) dataUsingEncoding:encoding] writeToFile:to atomically:YES];
}

// The masked copies read each log whole and run regexes over it: a big log would hold up the launch or a game's end, so
// the copying runs on one background queue, in order, and nothing waits for it.
static dispatch_queue_t logQueue(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ queue = dispatch_queue_create("shack.home.logs", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0)); });
    return queue;
}

static void mirrorLogs(void) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES)[0];
    NSString *to = [docs stringByAppendingPathComponent:@"Logs/Shared"];
    [fm removeItemAtPath:to error:NULL];
    [fm createDirectoryAtPath:to withIntermediateDirectories:YES attributes:nil error:NULL];
    NSString *library = [NSHomeDirectory() stringByAppendingPathComponent:@"Library"];
    [fm copyItemAtPath:[library stringByAppendingPathComponent:@"Logs"].stringByResolvingSymlinksInPath toPath:[to stringByAppendingPathComponent:@"Library Logs"] error:NULL];
    NSString *steamLogs = [library stringByAppendingPathComponent:@"Application Support/Steam/logs"].stringByResolvingSymlinksInPath;
    [fm createDirectoryAtPath:[to stringByAppendingPathComponent:@"Steam logs"] withIntermediateDirectories:YES attributes:nil error:NULL];
    for (NSString *name in [fm contentsOfDirectoryAtPath:steamLogs error:NULL])
        if ([name.pathExtension isEqualToString:@"txt"] && ![name hasPrefix:@"cef_log"])   // Chromium's can be huge
            [fm copyItemAtPath:[steamLogs stringByAppendingPathComponent:name] toPath:[to stringByAppendingFormat:@"/Steam logs/%@", name] error:NULL];
    NSString *group = ShackHomeGroup();   // what Documents/HomeExport.txt names (debugging a game's files in the shared home)
    if (group) ShackHomeExport([docs stringByAppendingPathComponent:@"HomeExport.txt"], [group stringByAppendingPathComponent:@"Home"], [to stringByAppendingPathComponent:@"HomeExport"]);
    NSString *playLogs = [group stringByAppendingPathComponent:@"Logs"];   // MacShack Play's Mac games write theirs there
    [fm createDirectoryAtPath:[to stringByAppendingPathComponent:@"Play logs"] withIntermediateDirectories:YES attributes:nil error:NULL];
    for (NSString *name in group ? [fm contentsOfDirectoryAtPath:playLogs error:NULL] : nil)
        if ([name.pathExtension isEqualToString:@"log"])
            ShackHomeCopyLogMasked([playLogs stringByAppendingPathComponent:name], [to stringByAppendingFormat:@"/Play logs/%@", name]);
}

void ShackHomeMirrorLogs(void) {
    dispatch_async(logQueue(), ^{ mirrorLogs(); });
}

static void keepGameLog(NSString *exe) {
    NSString *group = ShackHomeGroup(), *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES)[0];
    if (group && exe.length) {
        NSString *mine = [docs stringByAppendingFormat:@"/Logs/%@.log", exe];
        [NSFileManager.defaultManager removeItemAtPath:mine error:NULL];   // no log this time: no stale one either
        ShackHomeCopyLogMasked([group stringByAppendingFormat:@"/Logs/%@.log", exe], mine);
    }
    mirrorLogs();
}

void ShackHomeKeepGameLog(NSString *exe) {
    dispatch_async(logQueue(), ^{ keepGameLog(exe); });
}

NSString *ShackShareGameData(NSString *games, NSString *shared) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    for (NSString *name in [fm contentsOfDirectoryAtPath:games error:NULL]) {
        NSString *from = [games stringByAppendingPathComponent:name], *to = [shared stringByAppendingPathComponent:name];
        if ([@[@"app", @"args"] containsObject:name.pathExtension] || [name isEqual:@".DS_Store"] ||
            [[fm attributesOfItemAtPath:from error:NULL].fileType isEqual:NSFileTypeSymbolicLink]) continue;
        if ([fm fileExistsAtPath:to]) { [lines addObject:[name stringByAppendingString:@": already in the App Group's Games, left as is"]]; continue; }
        NSError *error = nil;
        [fm createDirectoryAtPath:shared withIntermediateDirectories:YES attributes:nil error:NULL];
        BOOL ok = [fm moveItemAtPath:from toPath:to error:&error] && [fm createSymbolicLinkAtPath:from withDestinationPath:to error:&error];
        [lines addObject:[NSString stringWithFormat:@"%@: %@", name, ok ? @"moved into the App Group's Games, linked" : error.localizedDescription]];
    }
    return [lines componentsJoinedByString:@"\n"];
}

NSString *ShackHomeImport(NSString *from, NSString *home) {
    NSFileManager *fm = NSFileManager.defaultManager;
    if (![fm fileExistsAtPath:from]) return @"";
    NSUInteger moved = 0;
    NSMutableArray<NSString *> *failed = [NSMutableArray array];
    for (NSString *rel in [fm enumeratorAtPath:from].allObjects) {
        NSString *src = [from stringByAppendingPathComponent:rel], *dst = [home stringByAppendingPathComponent:rel];
        BOOL dir = NO;
        if (![fm fileExistsAtPath:src isDirectory:&dir] || dir || [rel.lastPathComponent isEqual:@".DS_Store"]) continue;
        NSError *error = nil;
        [fm createDirectoryAtPath:dst.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:NULL];
        [fm removeItemAtPath:dst error:NULL];
        if ([fm moveItemAtPath:src toPath:dst error:&error]) moved++;
        else [failed addObject:[NSString stringWithFormat:@"%@ (%@)", rel, error.localizedDescription]];
    }
    if (!failed.count) [fm removeItemAtPath:from error:NULL];
    return [NSString stringWithFormat:@"imported %lu file(s) into the shared home%@", (unsigned long)moved,
            failed.count ? [@"; not moved: " stringByAppendingString:[failed componentsJoinedByString:@", "]] : @""];
}

NSString *ShackHomeExport(NSString *list, NSString *home, NSString *to) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    NSString *text = [NSString stringWithContentsOfFile:list encoding:NSUTF8StringEncoding error:NULL];
    for (NSString *raw in [text componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
        NSString *rel = [raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (!rel.length) continue;
        if ([rel hasPrefix:@"/"] || [rel.pathComponents containsObject:@".."]) { [lines addObject:[rel stringByAppendingString:@": refused (outside the home)"]]; continue; }
        NSString *from = [home stringByAppendingPathComponent:rel], *dst = [to stringByAppendingPathComponent:rel];
        if (![fm fileExistsAtPath:from]) { [lines addObject:[rel stringByAppendingString:@": missing"]]; continue; }
        NSError *error = nil;
        [fm createDirectoryAtPath:dst.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:NULL];
        [fm removeItemAtPath:dst error:NULL];
        [lines addObject:[NSString stringWithFormat:@"%@: %@", rel, [fm copyItemAtPath:from toPath:dst error:&error] ? @"copied" : error.localizedDescription]];
    }
    return [lines componentsJoinedByString:@"\n"];
}
