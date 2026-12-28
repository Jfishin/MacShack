#import "ShackMirror.h"
#import "ShackCompressed.h"
#import <fcntl.h>
#import <fts.h>
#import <sys/mount.h>
#import <unistd.h>

NSString *const ShackGamePreparing = @"ShackGamePreparing";
static NSString *gReport;
NSString *ShackMirrorReport(void) { NSString *was = gReport; gReport = nil; return was; }

static id refuse(NSError **error, NSString *why) {
    if (error) *error = [NSError errorWithDomain:@"MacShack.Mirror" code:1 userInfo:@{NSLocalizedDescriptionKey: why}];
    return nil;
}
static NSString *stamp(const struct stat *s) { return [NSString stringWithFormat:@"%lld %ld", (long long)s->st_size, (long)s->st_mtimespec.tv_sec]; }
static NSString *stampAt(NSString *path) { struct stat s; return !lstat(path.fileSystemRepresentation, &s) ? stamp(&s) : @""; }
static NSString *size(uint64_t bytes) { return [NSString stringWithFormat:@"%.1f GB", (double)bytes / 1e9]; }
// One spelling, as the installer's paths: NSString drops /private.
static NSDictionary *copiesOf(NSDictionary *kept, NSString *app, NSString *here) {
    NSMutableDictionary *all = [NSMutableDictionary dictionary];
    for (NSString *file in kept) all[[app stringByAppendingPathComponent:file]] = [here stringByAppendingPathComponent:file];
    return all;
}

NSString *ShackMirror(NSString *app, NSString *place, NSString *root, BOOL look, NSDictionary **copies, NSError **error) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *record = [root stringByAppendingPathComponent:@"unpacked.plist"], *name = app.lastPathComponent;
    NSString *here = [[root stringByAppendingPathComponent:@"Unpacked"] stringByAppendingPathComponent:name];
    NSString *info = stampAt([app stringByAppendingPathComponent:@"Contents/Info.plist"]), *title = name.stringByDeletingPathExtension;
    NSDictionary *was = [NSDictionary dictionaryWithContentsOfFile:record];
    if (![was[@"place"] isEqual:place] || ![was[@"files"] isKindOfClass:NSDictionary.class] || ![was[@"kept"] isKindOfClass:NSDictionary.class]) was = nil;
    // files: every compressed one, as it was on the drive; kept: those with a copy, and the copy's size
    BOOL same = was && !look && [was[@"info"] isEqual:info] && [was[@"at"] isEqual:app];
    if (same) for (NSString *file in was[@"files"]) if (![was[@"files"][file] isEqual:stampAt([app stringByAppendingPathComponent:file])]) { same = NO; break; }
    if (same) for (NSString *file in was[@"kept"]) if (![was[@"kept"][file] isEqual:stampAt([here stringByAppendingPathComponent:file])]) { same = NO; break; }
    if (same) { *copies = copiesOf(was[@"kept"], app, here); return [was[@"kept"] count] ? here : app; }

    NSMutableDictionary<NSString *, NSString *> *files = [NSMutableDictionary dictionary], *kept = [NSMutableDictionary dictionary];
    NSMutableArray<NSString *> *folders = [NSMutableArray array], *others = [NSMutableArray array], *unpack = [NSMutableArray array];
    uint64_t need = 0, all = 0, flagged = 0;
    char *const top[] = {(char *)app.fileSystemRepresentation, NULL};
    size_t skip = strlen(top[0]) + 1;
    FTS *walk = fts_open(top, FTS_PHYSICAL | FTS_NOCHDIR, NULL);
    if (!walk) return refuse(error, [NSString stringWithFormat:@"The files of “%@” can't be listed (%s).", title, strerror(errno)]);
    for (FTSENT *e; (e = fts_read(walk));) @autoreleasepool {
        NSString *file = strlen(e->fts_path) > skip ? @(e->fts_path + skip) : nil;
        if (e->fts_info == FTS_ERR || e->fts_info == FTS_DNR || e->fts_info == FTS_NS) {
            NSString *why = [NSString stringWithFormat:@"“%@” can't be read (%s). Is the drive still plugged in?", file ?: title, strerror(e->fts_errno)];
            fts_close(walk);
            return refuse(error, why);
        }
        if (!file || e->fts_info == FTS_DP) continue;
        if (e->fts_info == FTS_D) { [folders addObject:file]; continue; }
        if (!ShackCompressedIs(e->fts_accpath, e->fts_statp)) { [others addObject:file]; continue; }
        flagged += !!(e->fts_statp->st_flags & UF_COMPRESSED);
        files[file] = stamp(e->fts_statp);
        all += (uint64_t)e->fts_statp->st_size;
        NSString *copy = was[@"kept"][file];
        if (copy && [was[@"files"][file] isEqual:files[file]] && [copy isEqual:stampAt([here stringByAppendingPathComponent:file])]) kept[file] = copy;
        else if ([was[@"files"][file] isEqual:files[file]] && !copy && [was[@"done"] boolValue]) [others addObject:file];     // read whole before
        else { [unpack addObject:file]; need += (uint64_t)e->fts_statp->st_size; }
    }
    fts_close(walk);

    if (unpack.count) {
        struct statfs disk;
        if (![fm createDirectoryAtPath:here withIntermediateDirectories:YES attributes:nil error:error]) return nil;
        [[NSURL fileURLWithPath:root] setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:NULL];
        uint64_t room = !statfs(root.fileSystemRepresentation, &disk) ? disk.f_bavail * disk.f_bsize : UINT64_MAX;
        if (room < need + (500ull << 20))
            return refuse(error, [NSString stringWithFormat:@"iPadOS can't read the files in “%@” that macOS compressed. MacShack unpacks them onto this device once, which needs %@ free; it has %@.",
                                  title, size(need + (500ull << 20)), size(room)]);
    }
    NSString *(^save)(BOOL) = ^NSString *(BOOL done) {
        NSDictionary *now = @{@"place": place, @"info": info, @"at": app, @"files": files, @"kept": kept, @"done": @(done)};
        return [fm createDirectoryAtPath:root withIntermediateDirectories:YES attributes:nil error:NULL] && [now writeToFile:record atomically:YES] ? here : nil;
    };
    NSMutableArray<NSString *> *ways = [NSMutableArray array];
    NSCountedSet<NSString *> *told = [NSCountedSet set];
    uint64_t written = 0;
    NSString *failed = nil;
    NSUInteger failures = 0;
    for (NSString *file in unpack) @autoreleasepool {
        [NSNotificationCenter.defaultCenter postNotificationName:ShackGamePreparing object:
            [NSString stringWithFormat:@"Unpacking the compressed files of “%@”, the first time only: %@ of %@", title, size(written), size(need)]];
        NSString *from = [app stringByAppendingPathComponent:file], *to = [here stringByAppendingPathComponent:file], *part = [to stringByAppendingString:@".shackpart"];
        [fm createDirectoryAtPath:to.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:NULL];
        char how[1000] = "";
        bool whole = false;
        struct stat s;
        int out = open(part.fileSystemRepresentation, O_CREAT | O_TRUNC | O_RDWR | O_NOFOLLOW, 0644);
        int e = out < 0 ? errno : ShackCompressedUnpack(from.fileSystemRepresentation, out, &whole, how, sizeof how);
        if (!e && !whole) e = fstat(out, &s) || lstat(from.fileSystemRepresentation, &s) || fchmod(out, s.st_mode & 0777) ? errno : 0;
        if (out >= 0) close(out);
        if (!e && !whole) { unlink(to.fileSystemRepresentation); if (rename(part.fileSystemRepresentation, to.fileSystemRepresentation)) e = errno; }
        if (e || whole) unlink(part.fileSystemRepresentation);
        NSString *way = @(how);
        [told addObject:way];
        if (e || [told countForObject:way] == 1) [ways addObject:[NSString stringWithFormat:@"%@: %@", file, way]];
        if (e) {       // the drive's reader: the log gets every file's answer, in one go. No room here, or the drive gone: the end
            written += [files[file] longLongValue];
            [files removeObjectForKey:file];
            failures++;
            if (!failed) failed = file.lastPathComponent;
            if (e == ENOSPC || lstat(from.fileSystemRepresentation, &s)) break;
            continue;
        }
        if (whole) [others addObject:file];                                   // this iPadOS reads it: the drive's own will do
        else kept[file] = stampAt(to);
        written += [files[file] longLongValue];
    }
    gReport = !files.count && !failures ? nil : [NSString stringWithFormat:@"%lu files compressed by macOS (%@; %llu say so), %lu unpacked here%@%@", (unsigned long)(files.count + failures),
               size(all), flagged, (unsigned long)kept.count, ways.count ? @"\n  " : @"", [ways componentsJoinedByString:@"\n  "]];
    if (failed) {
        save(NO);       // the next start goes on from here
        return refuse(error, [NSString stringWithFormat:@"macOS compressed some of its files, and iPadOS can't read %lu of them from the drive (%@%@). "
                              "On the Mac, copy the game with the Terminal's cp -R, which unpacks them, and use that copy.", (unsigned long)failures, failed, failures > 1 ? @", …" : @""]);
    }

    // The folder: what came from an earlier look and is no longer needed goes, a file the game wrote stays.
    char *const mine[] = {(char *)here.fileSystemRepresentation, NULL};
    skip = strlen(mine[0]) + 1;
    if ((walk = [fm fileExistsAtPath:here] ? fts_open(mine, FTS_PHYSICAL | FTS_NOCHDIR, NULL) : NULL)) {
        for (FTSENT *e; (e = fts_read(walk));) @autoreleasepool {
            if (e->fts_info == FTS_SL || e->fts_info == FTS_SLNONE) unlink(e->fts_accpath);
            else if (e->fts_info == FTS_F && was[@"kept"][@(e->fts_path + skip)] && !kept[@(e->fts_path + skip)]) unlink(e->fts_accpath);
        }
        fts_close(walk);
    }
    if (kept.count) {
        for (NSString *folder in folders) if (![fm createDirectoryAtPath:[here stringByAppendingPathComponent:folder] withIntermediateDirectories:YES attributes:nil error:error]) return nil;
        for (NSString *file in others) @autoreleasepool {
            NSString *from = [app stringByAppendingPathComponent:file], *to = [here stringByAppendingPathComponent:file];
            char inside[PATH_MAX];                    // a link of the game's own (a framework's Versions) stays as it is
            ssize_t n = readlink(from.fileSystemRepresentation, inside, sizeof inside - 1);
            if (n > 0) inside[n] = 0;
            if (symlink(n > 0 ? inside : from.fileSystemRepresentation, to.fileSystemRepresentation) && errno != EEXIST)
                return refuse(error, [NSString stringWithFormat:@"“%@” could not be linked (%s).", file.lastPathComponent, strerror(errno)]);
        }
    }
    if (!save(YES)) return refuse(error, @"The list of its unpacked files could not be saved.");
    *copies = copiesOf(kept, app, here);
    return kept.count ? here : app;
}
