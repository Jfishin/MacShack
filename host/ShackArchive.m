#import "ShackArchive.h"
#include <fcntl.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <unistd.h>
#include <xlocale.h>

// libarchive ships in iOS and macOS (libarchive.tbd, -larchive) without headers in either SDK: the calls used here, as
// libarchive 3's archive.h and archive_entry.h declare them.
struct archive;
struct archive_entry;
struct archive *archive_read_new(void);
int archive_read_support_format_zip_seekable(struct archive *);
int archive_read_set_format_option(struct archive *, const char *, const char *, const char *);
int archive_read_open_filename(struct archive *, const char *, size_t);
int archive_read_next_header(struct archive *, struct archive_entry **);
int archive_read_data_block(struct archive *, const void **, size_t *, int64_t *);
int archive_read_has_encrypted_entries(struct archive *);
int archive_read_free(struct archive *);
int archive_errno(struct archive *);
const char *archive_error_string(struct archive *);
const char *archive_format_name(struct archive *);
const char *archive_entry_pathname(struct archive_entry *);
const char *archive_entry_symlink(struct archive_entry *);
int64_t archive_entry_size(struct archive_entry *);
time_t archive_entry_mtime(struct archive_entry *);
mode_t archive_entry_filetype(struct archive_entry *);
#define ARCHIVE_OK 0
#define ARCHIVE_EOF 1
#define ARCHIVE_WARN (-20)

NSString *const ShackArchiveStopped = @"Stopped.";

// One entry, in the archive's order. Unpacking takes only a file's bytes and date from the archive again: the rest was
// checked when it was listed.
@interface ShackArchiveEntry : NSObject {
@public
    NSData *name, *link;
    mode_t type;
    int64_t size;
    NSString *path, *target;   // path nil: left out
}
@end
@implementation ShackArchiveEntry
@end

// The sentences for the player. `inside` is the file it stopped in, when there is one.
static NSString *Damaged(NSString *name, NSString *inside) {
    return [NSString stringWithFormat:@"“%@” is damaged%@: download it again, or unpack it on a computer and add the folder.", name,
            inside ? [NSString stringWithFormat:@" (%@)", inside.lastPathComponent] : @" or not a .zip file"];
}
static NSString *Unreadable(struct archive *in, NSString *name, NSString *inside) {
    const char *why = archive_error_string(in) ?: "";
    int e = archive_errno(in);
    if (e > 0 && e != EFTYPE) return [NSString stringWithFormat:@"“%@” could not be read: %s.", name, strerror(e)];
    if (!strstr(why, "Unsupported ZIP compression")) return Damaged(name, inside);
    return [NSString stringWithFormat:@"“%@” is packed %@: unpack it on a computer and add the folder instead.", name,
            strstr(why, "deflation-64") ? @"with Deflate64, which MacShack can't unpack"   // Explorer's way with files over 2 GB
                                        : @"in a way that MacShack can't unpack"];
}
static NSString *Unwritable(NSString *name, NSString *path) {
    return [NSString stringWithFormat:@"“%@” could not be unpacked: %s (%@).", name, strerror(errno), path.lastPathComponent];
}

// Reads the zip's own list, at its end. libarchive's other zip reader goes from the front: it takes a download that was
// cut off, with a Mac app's links as files. Without "mac-ext" the Mac's extras are entries like any other; with it, Apple's
// libarchive refuses a zip that has a .DS_Store in __MACOSX.
static struct archive *Open(NSString *file, NSString **failure) {
    struct archive *in = archive_read_new();
    archive_read_support_format_zip_seekable(in);
    archive_read_set_format_option(in, "zip", "mac-ext", NULL);
    if (archive_read_open_filename(in, file.fileSystemRepresentation, 1 << 16) == ARCHIVE_OK) return in;
    *failure = Unreadable(in, file.lastPathComponent, nil);
    archive_read_free(in);
    return NULL;
}

// The code page of names that are not UTF-8 (Explorer writes the PC's own, and the zip does not say which): Japanese,
// Chinese or Korean when Foundation can read them so and most such letters stand next to another, else the DOS page of
// Western Europe, which gives every byte a letter. A wrong guess (Russian, Polish) costs letters, never the unpacking.
static NSStringEncoding PageOf(NSData *names) {
    NSNumber *(^page)(CFStringEncodings) = ^(CFStringEncodings one) { return @(CFStringConvertEncodingToNSStringEncoding((CFStringEncoding)one)); };
    NSArray *asian = @[page(kCFStringEncodingDOSJapanese), page(kCFStringEncodingDOSChineseSimplif),
                       page(kCFStringEncodingDOSKorean), page(kCFStringEncodingDOSChineseTrad)];
    NSString *text = nil;
    NSStringEncoding found = [NSString stringEncodingForData:names encodingOptions:@{NSStringEncodingDetectionAllowLossyKey: @NO,
        NSStringEncodingDetectionUseOnlySuggestedEncodingsKey: @YES, NSStringEncodingDetectionSuggestedEncodingsKey: asian}
        convertedString:&text usedLossyConversion:NULL];
    NSUInteger wide = 0, pairs = 0;
    BOOL (^isWide)(NSUInteger) = ^BOOL(NSUInteger i) { return i < text.length && [text characterAtIndex:i] >= 0x2E80; };
    for (NSUInteger i = 0; i < text.length; i++) if (isWide(i)) { wide++; pairs += isWide(i + 1) || (i && isWide(i - 1)); }
    return found && pairs * 2 > wide ? found : page(kCFStringEncodingDOSLatin1).unsignedIntegerValue;
}
// Composed, as Windows writes names: a game may compare them letter by letter.
static NSString *Text(NSData *raw, NSStringEncoding page) {
    NSString *text = [[NSString alloc] initWithData:raw encoding:NSUTF8StringEncoding] ?: [[NSString alloc] initWithData:raw encoding:page];
    return text.precomposedStringWithCanonicalMapping;
}

// Split as the kernel reads a path: NSString's searches do not find a `/` that has an accent after it.
static NSArray<NSString *> *Split(NSString *path, NSString *separators) {
    return [path componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:separators]];
}

// A link's target stays in the folder: relative, its `..` all in front and no more of them than folders above the link.
// Those folders are real ones (a name cannot be a link and a folder), and a name after them can only step into the tree,
// through links that passed the same check; a `..` after a name could climb from where such a link led.
static BOOL StaysInside(NSString *target, NSUInteger depth) {
    NSArray<NSString *> *parts = Split(target, @"/");
    if (!parts[0].length) return NO;
    BOOL named = NO;
    for (NSString *part in parts) {
        if ([part isEqualToString:@".."]) { if (named || !depth--) return NO; }
        else if (part.length && ![part isEqualToString:@"."]) named = YES;
    }
    return YES;
}

// Finds each entry's place, and the folders to make for them, each after the one it is in; or says why it must not be
// unpacked. Windows and macOS see Data and data as one folder, iOS as two: the first spelling holds.
static NSString *Place(NSArray<ShackArchiveEntry *> *entries, NSStringEncoding page, NSString *name, NSMutableArray<NSString *> *order) {
    NSMutableDictionary<NSString *, NSString *> *folders = [NSMutableDictionary dictionary];   // by their names in lower case
    NSMutableDictionary<NSString *, ShackArchiveEntry *> *files = [NSMutableDictionary dictionary];
    for (ShackArchiveEntry *one in entries) @autoreleasepool {
        if (order.count > 100000) return Damaged(name, nil);   // whole paths: a small list of deep ones would take gigabytes
        NSString *path = Text(one->name, page);
        if (path.length >= PATH_MAX) { errno = ENAMETOOLONG; return Unwritable(name, path); }
        NSArray<NSString *> *all = Split(path, @"/\\");   // `\` from old Windows zippers
        NSMutableArray<NSString *> *parts = [all mutableCopy];
        [parts removeObject:@""]; [parts removeObject:@"."];
        NSString *last = parts.lastObject;
        if (!last && one->size) return Damaged(name, @"a file without a name");
        if (!last) continue;   // "./" is the folder itself
        if (S_ISLNK(one->type)) one->target = Text(one->link, page);
        if ([parts containsObject:@"__MACOSX"] || [last hasPrefix:@"._"] || [last isEqualToString:@".DS_Store"] ||
            [one->target isEqualToString:@"/Applications"]) continue;   // the link beside an app on a disk image
        BOOL folder = S_ISDIR(one->type) || !all.lastObject.length;
        if (!folder && !S_ISREG(one->type) && !one->target)
            return [NSString stringWithFormat:@"“%@” is not safe to unpack: “%@” is not a file or folder.", name, last];
        if (!all[0].length || [parts containsObject:@".."] || (one->target && !StaysInside(one->target, parts.count - 1)))
            return [NSString stringWithFormat:@"“%@” is not safe to unpack: “%@” leads out of the game's folder.", name, last];
        NSString *at = @"";
        for (NSUInteger i = 0; i < parts.count; i++) {
            NSString *so = [at stringByAppendingString:parts[i]], *key = so.lowercaseString;
            BOOL isFile = !folder && i == parts.count - 1;
            ShackArchiveEntry *earlier = files[key];
            if (isFile ? folders[key] != nil : earlier != nil)
                return [NSString stringWithFormat:@"“%@” can't be unpacked: “%@” is in it both as a file and as a folder.", name, parts[i]];
            if (isFile) {
                one->path = so;
                if (earlier) { one->path = earlier->path; earlier->path = nil; }   // the same file again: the later one counts
                files[key] = one;
            } else {
                if (!folders[key]) { folders[key] = [so stringByAppendingString:@"/"]; [order addObject:folders[key]]; }
                at = folders[key];
            }
        }
    }
    return nil;
}

@implementation ShackArchive { NSString *_file; NSArray<ShackArchiveEntry *> *_entries; NSArray<NSString *> *_folders; }

// libarchive reads names in the thread's locale. In "C", the one an app starts with, it takes half of some Japanese letters
// for a `\`: the name would split there, and a file whose name ends so would count as a folder.
static locale_t gUTF8;
+ (void)initialize { gUTF8 = newlocale(LC_CTYPE_MASK, "UTF-8", NULL); }

+ (instancetype)open:(NSString *)file failure:(NSString **)failure {
    NSString *name = file.lastPathComponent, *why = nil;
    struct archive *in = Open(file, failure);
    if (!in) return nil;
    NSMutableArray<ShackArchiveEntry *> *entries = [NSMutableArray array];
    NSMutableData *foreign = [NSMutableData data];   // names that are not UTF-8
    NSMutableSet<NSString *> *tried = [NSMutableSet set];
    int64_t total = 0;
    struct archive_entry *entry;
    int r;
    locale_t before = uselocale(gUTF8);
    while ((r = archive_read_next_header(in, &entry)) == ARCHIVE_OK || r == ARCHIVE_WARN) @autoreleasepool {
        if (archive_read_has_encrypted_entries(in) == 1) break;
        // Each way of packing is tried once: one that iOS cannot read shows here, not after gigabytes.
        NSString *packing = @(archive_format_name(in) ?: "");
        if (![tried containsObject:packing]) {
            const void *bytes; size_t count; int64_t offset;
            int got = archive_read_data_block(in, &bytes, &count, &offset);
            if (got == ARCHIVE_OK) [tried addObject:packing];
            else if (got != ARCHIVE_EOF) break;   // the end: an empty file, the next one will show
        }
        const char *raw = archive_entry_pathname(entry) ?: "", *link = archive_entry_symlink(entry) ?: "";
        ShackArchiveEntry *one = [ShackArchiveEntry new];
        one->name = [NSData dataWithBytes:raw length:strlen(raw)];
        one->link = [NSData dataWithBytes:link length:strlen(link)];
        one->type = archive_entry_filetype(entry);
        one->size = archive_entry_size(entry);
        if (![NSString stringWithUTF8String:raw]) { [foreign appendData:one->name]; [foreign appendBytes:"\n" length:1]; }
        [entries addObject:one];
        // No game has a petabyte or a million files: a list that says so is there to fill the memory.
        if (one->size > 1LL << 50 || (total += one->size) > 1LL << 50 || entries.count > 1000000) break;
    }
    uselocale(before);
    if (archive_read_has_encrypted_entries(in) == 1)
        why = [NSString stringWithFormat:@"“%@” is protected with a password: unpack it on a computer and add the folder instead.", name];
    else if (r != ARCHIVE_EOF) why = Unreadable(in, name, nil);
    archive_read_free(in);

    NSMutableArray<NSString *> *folders = [NSMutableArray array], *files = [NSMutableArray array];
    NSMutableArray<NSNumber *> *sizes = [NSMutableArray array];
    why = why ?: Place(entries, PageOf(foreign), name, folders);
    if (why) { *failure = why; return nil; }
    for (ShackArchiveEntry *one in entries) {
        one->name = one->link = nil;
        if (one->path) { [files addObject:one->path]; [sizes addObject:@(one->size)]; }
    }
    ShackArchive *me = [self new];
    me->_file = file;
    me->_entries = entries;
    me->_folders = folders;
    me->_files = files;
    me->_sizes = sizes;
    return me;
}

- (NSString *)unpackInto:(NSString *)dir progress:(BOOL (^)(int64_t))progress {
    NSString *name = _file.lastPathComponent, *failure = nil;
    NSError *error = nil;
    if (![NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:&error])
        return [NSString stringWithFormat:@"“%@” could not be unpacked: %@", name, error.localizedDescription];
    for (NSString *folder in _folders)
        if (mkdir([dir stringByAppendingPathComponent:folder].UTF8String, 0755)) return Unwritable(name, folder);
    struct archive *in = Open(_file, &failure);
    if (!in) return failure;
    locale_t before = uselocale(gUTF8);

    __block int64_t written = 0;
    __block uint64_t told = 0;
    BOOL (^stopped)(size_t) = ^BOOL(size_t more) {
        written += (int64_t)more;
        uint64_t now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
        if (!progress || now - told < NSEC_PER_SEC / 20) return NO;
        told = now;
        return !progress(written);
    };
    for (ShackArchiveEntry *one in _entries) @autoreleasepool {
        struct archive_entry *entry;
        int r = archive_read_next_header(in, &entry);
        if (r != ARCHIVE_OK && r != ARCHIVE_WARN) { failure = Unreadable(in, name, one->path); break; }
        if (!one->path) continue;
        if (stopped(0)) { failure = ShackArchiveStopped; break; }
        const char *to = [dir stringByAppendingPathComponent:one->path].UTF8String;
        if (one->target) {
            if (symlink(one->target.UTF8String, to)) { failure = Unwritable(name, one->path); break; }
            continue;
        }
        int fd = open(to, O_WRONLY | O_CREAT | O_EXCL, 0755);   // not the archive's mode: a program can run, nothing is setuid
        if (fd < 0) { failure = Unwritable(name, one->path); break; }
        const void *bytes; size_t count; int64_t offset, left = one->size;
        while (!failure && (r = archive_read_data_block(in, &bytes, &count, &offset)) == ARCHIVE_OK) {
            size_t block = count;
            if ((left -= (int64_t)count) < 0)   // the check for free space went by the list
                failure = [NSString stringWithFormat:@"“%@” holds more than its list says (%@): unpack it on a computer and add "
                           "the folder instead.", name, one->path.lastPathComponent];
            for (ssize_t did; !failure && count; bytes = (const char *)bytes + did, count -= (size_t)did)
                if ((did = write(fd, bytes, count)) < 0) { failure = Unwritable(name, one->path); break; }
            if (!failure && stopped(block)) failure = ShackArchiveStopped;
        }
        if (!failure && (r != ARCHIVE_EOF || left)) failure = Unreadable(in, name, one->path);
        futimes(fd, (struct timeval[2]){{archive_entry_mtime(entry), 0}, {archive_entry_mtime(entry), 0}});
        if (close(fd) && !failure) failure = Unwritable(name, one->path);
        if (failure) break;
    }
    uselocale(before);
    archive_read_free(in);
    if (!failure && progress && !progress(written)) failure = ShackArchiveStopped;
    return failure;
}
@end
