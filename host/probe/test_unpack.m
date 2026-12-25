// Mac check of a player's .zip (host/ShackArchive.m). Good ones: the list, read before anything is written, is exactly what
// lies in the folder afterwards; names from Windows PCs, Japanese ones too; one file spelled two ways; a file over 4 GB
// and more files than 65,535, in little memory; progress and Stop. The others (locked, damaged, untrue about sizes,
// leading out of the folder, a full disk) fail with a sentence that names the archive, and leave nothing outside.
//   clang -fobjc-arc host/ShackArchive.m host/probe/test_unpack.m -framework Foundation -larchive -o /tmp/t && /tmp/t
// expect `unpack ok` (it needs 5 GB of disk while it runs). With iOS's libarchive, in the simulator:
//   xcrun --sdk iphonesimulator clang -arch arm64 -mios-simulator-version-min=26.0 -fobjc-arc host/ShackArchive.m \
//     host/probe/test_unpack.m -framework Foundation -larchive -o /tmp/t && xcrun simctl spawn booted /tmp/t
#import "../ShackArchive.h"
#include <fcntl.h>
#include <signal.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <unistd.h>

// libarchive's writing half, as its archive.h and archive_entry.h declare it.
struct archive;
struct archive_entry;
struct archive *archive_write_new(void);
int archive_write_set_format_zip(struct archive *);
int archive_write_zip_set_compression_store(struct archive *);
int archive_write_zip_set_compression_deflate(struct archive *);
int archive_write_set_bytes_in_last_block(struct archive *, int);
int archive_write_open(struct archive *, void *, void *, ssize_t (*)(struct archive *, void *, const void *, size_t), void *);
int archive_write_header(struct archive *, struct archive_entry *);
ssize_t archive_write_data(struct archive *, const void *, size_t);
int archive_write_free(struct archive *);
struct archive_entry *archive_entry_new(void);
void archive_entry_set_pathname(struct archive_entry *, const char *);
void archive_entry_set_mode(struct archive_entry *, mode_t);
void archive_entry_set_size(struct archive_entry *, int64_t);
void archive_entry_set_mtime(struct archive_entry *, time_t, long);
void archive_entry_set_symlink(struct archive_entry *, const char *);
void archive_entry_free(struct archive_entry *);

static NSFileManager *fm;
static NSString *gRoot;
static void check(BOOL ok, NSString *what) { if (!ok) { fprintf(stderr, "FAIL: %s\n", what.UTF8String); exit(1); } }
static NSString *At(NSString *name) { return [gRoot stringByAppendingPathComponent:name]; }
static NSString *New(void) { return At(NSUUID.UUID.UUIDString); }
static NSData *Bytes(NSString *dir, NSString *path) { return [NSData dataWithContentsOfFile:[dir stringByAppendingPathComponent:path]]; }
static BOOL Says(NSString *dir, NSString *path, const char *text) { return [Bytes(dir, path) isEqual:[NSData dataWithBytes:text length:strlen(text)]]; }
static struct stat Stat(NSString *dir, NSString *path) {
    struct stat st;
    check(lstat([dir stringByAppendingPathComponent:path].UTF8String, &st) == 0, path);
    return st;
}

// A zip by hand, so that each field can lie. mode 0: packed on Windows. size: what the list says, when that is not true.
typedef struct { const char *name, *data; mode_t mode; int64_t size; uint16_t flags, method; } Entry;
static NSString *Zip(NSString *name, const Entry *entries, size_t count) {
    NSMutableData *zip = [NSMutableData data], *list = [NSMutableData data];
    for (const Entry *e = entries; e < entries + count; e++) {
        uint32_t length = (uint32_t)strlen(e->data ?: ""), crc = ~0u, at = (uint32_t)zip.length;
        for (uint32_t i = 0; i < length; i++) {
            crc ^= (uint8_t)e->data[i];
            for (int k = 0; k < 8; k++) crc = crc >> 1 ^ (crc & 1 ? 0xEDB88320 : 0);
        }
        int64_t size = e->size ?: length;
        BOOL big = (uint64_t)size > UINT32_MAX;
        struct __attribute__((packed)) { uint16_t id, length; int64_t size; } zip64 = {1, 8, size};
        struct __attribute__((packed)) { uint16_t needs, flags, method, time, date; uint32_t crc, packed, size; uint16_t name, extra; }
            head = {20, e->flags, e->method, 0, 0x5A21, ~crc, length, big ? UINT32_MAX : (uint32_t)size, strlen(e->name), big ? sizeof zip64 : 0},
            local = head;
        if (e->flags & 8) local.crc = local.packed = local.size = 0;   // a streaming zipper: they come after the data
        [zip appendBytes:"PK\3\4" length:4]; [zip appendBytes:&local length:sizeof local];
        [zip appendBytes:e->name length:head.name]; [zip appendBytes:&zip64 length:head.extra];
        [zip appendBytes:e->data ?: "" length:length];
        if (e->flags & 8) { [zip appendBytes:"PK\7\10" length:4]; [zip appendBytes:&head.crc length:12]; }
        uint16_t by = e->mode ? 3 << 8 : 0;
        struct __attribute__((packed)) { uint16_t comment, disk, internal; uint32_t external, at; } tail = {0, 0, 0, (uint32_t)e->mode << 16, at};
        [list appendBytes:"PK\1\2" length:4]; [list appendBytes:&by length:2]; [list appendBytes:&head length:sizeof head];
        [list appendBytes:&tail length:sizeof tail]; [list appendBytes:e->name length:head.name]; [list appendBytes:&zip64 length:head.extra];
    }
    struct __attribute__((packed)) { uint16_t disk, start, here, count; uint32_t size, at; uint16_t comment; }
        end = {0, 0, count, count, (uint32_t)list.length, (uint32_t)zip.length, 0};
    [zip appendData:list]; [zip appendBytes:"PK\5\6" length:4]; [zip appendBytes:&end length:sizeof end];
    NSString *file = [At(name) stringByAppendingPathExtension:@"zip"];
    check([zip writeToFile:file atomically:NO], file);
    return file;
}
#define ZIP(name, ...) Zip(name, (Entry[]){__VA_ARGS__}, sizeof (Entry[]){__VA_ARGS__} / sizeof(Entry))

// An ordinary zip, by libarchive. Zeros become holes in the file, so a huge one takes no room.
static ssize_t Sparse(struct archive *a, void *fd, const void *bytes, size_t size) {
    static const char zeros[1 << 20];
    if (size <= sizeof zeros && !memcmp(bytes, zeros, size)) return lseek(*(int *)fd, size, SEEK_CUR) < 0 ? -1 : (ssize_t)size;
    return write(*(int *)fd, bytes, size);
}
static NSString *Pack(NSString *name, BOOL store, void (^fill)(struct archive *out)) {
    NSString *file = [At(name) stringByAppendingPathExtension:@"zip"];
    int fd = open(file.UTF8String, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    struct archive *out = archive_write_new();
    archive_write_set_format_zip(out);
    archive_write_set_bytes_in_last_block(out, 1);   // no padding at the end
    store ? archive_write_zip_set_compression_store(out) : archive_write_zip_set_compression_deflate(out);
    check(archive_write_open(out, &fd, NULL, Sparse, NULL) == 0, file);
    fill(out);
    check(archive_write_free(out) == 0 && close(fd) == 0, file);
    return file;
}
static const time_t kDate = 1234567890;
static void Put(struct archive *out, NSString *path, mode_t mode, int64_t zeros, const void *data, size_t size) {   // a link's data is its target
    struct archive_entry *entry = archive_entry_new();
    archive_entry_set_pathname(entry, path.UTF8String);
    archive_entry_set_mode(entry, mode);
    archive_entry_set_mtime(entry, kDate, 0);
    if (S_ISLNK(mode)) archive_entry_set_symlink(entry, data); else archive_entry_set_size(entry, zeros + (int64_t)size);
    check(archive_write_header(out, entry) == 0, path);
    static const char none[1 << 20];
    for (int64_t left = zeros; left > 0; left -= sizeof none) archive_write_data(out, none, (size_t)MIN(left, (int64_t)sizeof none));
    if (S_ISREG(mode)) check(archive_write_data(out, data, size) == (ssize_t)size, path);
    archive_entry_free(entry);
}

static ShackArchive *Open(NSString *zip) {
    NSString *why = nil;
    ShackArchive *archive = [ShackArchive open:zip failure:&why];
    check(archive != nil, [NSString stringWithFormat:@"%@ opens: %@", zip.lastPathComponent, why]);
    return archive;
}

// Unpacks into a new folder and returns it: there is what the list said before, name by name and size by size, and all of
// it can be used, whatever the archive says of permissions.
static NSString *Unpacked(NSString *zip) {
    ShackArchive *archive = Open(zip);
    NSString *dir = New(), *why = [archive unpackInto:dir progress:nil];
    check(!why, why);
    NSMutableDictionary *there = [NSMutableDictionary dictionary];
    for (NSString *path in [fm enumeratorAtPath:dir]) {
        struct stat st = Stat(dir, path);
        BOOL link = S_ISLNK(st.st_mode);
        check(link || ((S_ISREG(st.st_mode) || S_ISDIR(st.st_mode)) && (st.st_mode & 07777) == 0755), [NSString stringWithFormat:@"%@ has mode %o", path, st.st_mode]);
        if (!S_ISDIR(st.st_mode)) there[path] = @(link ? 0 : st.st_size);
    }
    check(archive.files.count == there.count && [there isEqual:[NSDictionary dictionaryWithObjects:archive.sizes forKeys:archive.files]],
          [NSString stringWithFormat:@"%@ lists %@ %@, unpacks %@", zip.lastPathComponent, archive.files, archive.sizes, there]);
    return dir;
}
static NSString *Holds(NSString *zip, NSArray<NSString *> *files) {
    NSArray *got = [Open(zip).files sortedArrayUsingSelector:@selector(compare:)];
    check([got isEqual:[files sortedArrayUsingSelector:@selector(compare:)]], [NSString stringWithFormat:@"%@ holds %@", zip.lastPathComponent, got]);
    return Unpacked(zip);
}

// Fails with one sentence that names the archive and has `words` in it: at once, or (late) only while it unpacks.
static NSString *Fails(NSString *zip, NSString *words, BOOL late) {
    NSString *why = nil, *box = New(), *dir = [box stringByAppendingPathComponent:@"game"], *name = zip.lastPathComponent;
    [fm createDirectoryAtPath:box withIntermediateDirectories:YES attributes:nil error:nil];
    ShackArchive *archive = [ShackArchive open:zip failure:&why];
    check(late == (archive != nil), [NSString stringWithFormat:@"%@ is refused %@: %@", name, late ? @"only while it unpacks" : @"at once", why]);
    if (archive) why = [archive unpackInto:dir progress:nil];
    BOOL named = [why containsString:[NSString stringWithFormat:@"“%@”", name]], one = [why hasSuffix:@"."] && ![why containsString:@"\n"];
    check(named && one && [why containsString:words], [NSString stringWithFormat:@"%@ says %@: %@", name, words, why]);
    check([[fm contentsOfDirectoryAtPath:box error:nil] isEqual:late ? @[@"game"] : @[]] && ![fm fileExistsAtPath:At(@"evil")],
          [name stringByAppendingString:@" leaves nothing outside the folder"]);
    return dir;
}
static void Refused(NSString *zip, NSString *words) { Fails(zip, words, NO); }

int main(void) {
    @autoreleasepool {
        fm = NSFileManager.defaultManager;
        gRoot = [NSTemporaryDirectory() stringByAppendingPathComponent:[@"unpack-" stringByAppendingString:NSUUID.UUID.UUIDString]];
        [fm createDirectoryAtPath:gRoot withIntermediateDirectories:YES attributes:nil error:nil];
        atexit_b(^{ [fm removeItemAtPath:gRoot error:nil]; });

        // A Mac app: its framework's links, an empty file, an executable (setuid must go), a folder without permission bits.
        NSMutableData *noise = [NSMutableData dataWithLength:1000003];
        arc4random_buf(noise.mutableBytes, noise.length);
        NSString *app = Pack(@"Game", NO, ^(struct archive *out) {
            Put(out, @"Game.app/Contents/MacOS/Game", S_IFREG | 04755, 0, noise.bytes, noise.length);
            Put(out, @"Game.app/Contents/Frameworks/X.framework/X", S_IFLNK | 0755, 0, "Versions/Current/X", 0);
            Put(out, @"Game.app/Contents/Frameworks/X.framework/Versions/Current", S_IFLNK | 0755, 0, "A", 0);
            Put(out, @"Game.app/Contents/Frameworks/X.framework/Versions/A/X", S_IFREG | 0755, 0, "code", 4);
            Put(out, @"Game.app/Contents/Resources/", S_IFDIR, 0, NULL, 0);
            Put(out, @"Game.app/Contents/Resources/en/up", S_IFLNK | 0755, 0, "../../MacOS/Game", 0);
            Put(out, @"Game.app/Contents/Resources/empty", S_IFREG | 0444, 0, NULL, 0);
            Put(out, @"Game.app/Contents/Resources/.DS_Store", S_IFREG | 0644, 0, "x", 1);
            Put(out, @"Game.app/Contents/Resources/._empty", S_IFREG | 0644, 0, "x", 1);
            Put(out, @"Game.app/Contents/Saves/", S_IFDIR | 0755, 0, NULL, 0);
        });
        NSString *dir = Unpacked(app);
        check(Open(app).files.count == 6, @"without .DS_Store and ._ files");
        check([Bytes(dir, @"Game.app/Contents/MacOS/Game") isEqual:noise], @"the same bytes");
        check([Bytes(dir, @"Game.app/Contents/Resources/en/up") isEqual:noise], @"a link up and down again");
        check(Says(dir, @"Game.app/Contents/Frameworks/X.framework/X", "code"), @"a framework's links");
        check(S_ISDIR(Stat(dir, @"Game.app/Contents/Saves").st_mode), @"an empty folder");
        check(Stat(dir, @"Game.app/Contents/MacOS/Game").st_mtime == kDate, @"the file's own date");

        // Names. Apple's libarchive refuses a .DS_Store in __MACOSX, unless its own handling of that folder is off.
        dir = Holds(ZIP(@"mac extras", {"Game/a.txt", "1"}, {"__MACOSX/Game/"}, {"__MACOSX/Game/._a.txt", "x"}, {"__MACOSX/.DS_Store", "x"},
                        {"Applications", "/Applications", S_IFLNK | 0755}), @[@"Game/a.txt"]);   // the link beside an app on a disk image
        check([[fm contentsOfDirectoryAtPath:dir error:nil] isEqual:@[@"Game"]], @"nor the extras' folders");
        Holds(ZIP(@"dots", {"./"}, {"/"}, {""}, {"./a/./b.txt", "1"}, {"a//c.txt", "2"}), @[@"a/b.txt", @"a/c.txt"]);
        dir = Unpacked(ZIP(@"backslashes", {"Game\\Data\\"}, {"Game\\a.txt", "1"}, {"Game/Empty\\"}, {"Game\\Data\\b.txt", "2"}));
        check(Says(dir, @"Game/Data/b.txt", "2") && S_ISDIR(Stat(dir, @"Game/Empty").st_mode), @"folders from backslashes");
        // Half of ソ, 能 and 表 is a backslash in Shift-JIS; a name that ends in one is still a file's.
        Holds(ZIP(@"Japanese", {"\x83\x5C\x83\x74\x83\x67.exe", "MZ"}, {"\x91\xCC\x8C\xB1\x94\xC5/\x94\x5C\x97\xCD.dat", "1"},
                  {"\x91\xCC\x8C\xB1\x94\xC5\\\x95\x5C\x8E\xA6.txt", "2"}, {"\x88\xEA\x97\x97\x95\x5C", "3"}),
              @[@"ソフト.exe", @"体験版/能力.dat", @"体験版/表示.txt", @"一覧表"]);
        Holds(ZIP(@"German", {"Spiel\\\x9A" "bersicht Gr\x94\xE1" "e.txt", "1"}), @[@"Spiel/Übersicht Größe.txt"]);
        Holds(ZIP(@"UTF-8", {"Gro\u0308ße/東方.exe", "1", 0, 0, 0x800}, {"Pokémon.exe", "2"}), @[@"Größe/東方.exe", @"Pokémon.exe"]);

        // One file twice, also by case or accents: one file, the later one, as Windows would leave it.
        dir = Unpacked(ZIP(@"twice", {"Data/a.txt", "old"}, {"data/b.txt", "2"}, {"DATA/A.TXT", "newer"}, {"Größe", "old"}, {"Gro\u0308ße", "newer"}));
        check(Says(dir, @"Data/a.txt", "newer") && Says(dir, @"Data/b.txt", "2") && Says(dir, @"Größe", "newer"), @"the later one counts");
        check([fm contentsOfDirectoryAtPath:dir error:nil].count == 2, @"one folder, one file");
        Refused(ZIP(@"file, then folder", {"data", "1"}, {"Data/a.txt", "2"}), @"as a folder");
        Refused(ZIP(@"folder, then file", {"Data/a.txt", "2"}, {"data", "1"}), @"as a folder");
        Refused(ZIP(@"through a link", {"a/x", "1"}, {"l", "a", S_IFLNK | 0755}, {"l/y", "2"}), @"as a folder");

        // Out of the folder. An accent after the `/` hides it from NSString's searches, but not from the kernel.
        for (NSString *evil in @[@"../evil", @"a/../../evil", @"a\\..\\..\\evil", @"..\\evil", At(@"evil"), @"\\evil", @"../\u0301evil", @"..\\\u0301evil"])
            Refused(ZIP(@"path", {"ok.txt", "1"}, {evil.UTF8String, "x"}), @"leads out");
        for (NSString *evil in @[At(@"evil"), @"../evil", @"a/../../evil", @"..", @"", @"../\u0301evil", @"a/../\u0301evil"])
            Refused(ZIP(@"link", {"ok.txt", "1"}, {"l", evil.UTF8String, S_IFLNK | 0755}), @"leads out");
        Refused(ZIP(@"chain", {"d1/d2/top", "../..", S_IFLNK | 0755}, {"d1/x", "d2/top/../evil", S_IFLNK | 0755}), @"leads out");
        Refused(ZIP(@"socket", {"s", NULL, S_IFSOCK | 0755}), @"not safe");
        Holds(ZIP(@"pipe", {"p", NULL, S_IFIFO | 0644}), @[@"p"]);   // libarchive makes a plain file of it
        NSString *deep = [@"" stringByPaddingToLength:PATH_MAX withString:@"d/" startingAtIndex:0];
        Refused(ZIP(@"deep", {[deep stringByAppendingString:@"x"].UTF8String, "1"}), @"File name too long");
        NSString *swapped = ZIP(@"swapped", {"a.txt", "1"}), *box = New();   // after its list was read
        ShackArchive *before = Open(swapped);
        ZIP(@"swapped", {"../evil", "x", S_IFLNK | 0755});
        check([before unpackInto:[box stringByAppendingPathComponent:@"game"] progress:nil] != nil, @"another archive under its name");
        check([[fm contentsOfDirectoryAtPath:box error:nil] isEqual:@[@"game"]], @"which leaves nothing outside the folder");

        // Not to be unpacked here, or damaged.
        Refused(ZIP(@"locked", {"a.txt", "1"}, {"b.txt", "0123456789abc", 0, 0, 1}), @"password");
        Refused(ZIP(@"Explorer", {"empty", NULL, 0, 0, 0, 9}, {"a.txt", "1"}, {"big.pak", "1", 0, 0, 0, 9}), @"Deflate64");
        Refused(ZIP(@"nameless", {"a.txt", "1"}, {"", "2"}), @"damaged");
        Refused(ZIP(@"endless", {"a", "1", 0, 1LL << 62}, {"b", "1", 0, 1LL << 62}), @"damaged");
        Refused(ZIP(@"endless and empty", {"a", NULL, 0, 1LL << 62}), @"damaged");
        Refused(ZIP(@"below zero", {"a", "1", 0, -1}), @"damaged");
        Refused(At(@"missing.zip"), @"No such file");
        NSData *whole = [NSData dataWithContentsOfFile:app];
        [[whole subdataWithRange:NSMakeRange(0, whole.length - 30)] writeToFile:At(@"cut.zip") atomically:NO];
        Refused(At(@"cut.zip"), @"damaged");
        [@"<html>Not found</html>" writeToFile:At(@"page.zip") atomically:NO encoding:NSUTF8StringEncoding error:nil];
        Refused(At(@"page.zip"), @"damaged");
        NSMutableData *flipped = [NSMutableData dataWithContentsOfFile:ZIP(@"flipped", {"ok.txt", "1"}, {"b.txt", "a stored text"})];
        NSRange text = [flipped rangeOfData:[NSData dataWithBytes:"stored" length:6] options:0 range:NSMakeRange(0, flipped.length)];
        [flipped replaceBytesInRange:text withBytes:"broken"];
        [flipped writeToFile:At(@"flipped.zip") atomically:NO];
        Fails(At(@"flipped.zip"), @"b.txt", YES);

        // Sizes: from the list at the end when they come after the data; untrue ones stop the unpacking.
        NSString *streamed = ZIP(@"streamed", {"a.txt", "12345", 0, 0, 8}, {"b.txt", "1", 0, 0, 8});
        check([Open(streamed).sizes isEqual:(@[@5, @1])], @"sizes after the data");
        Unpacked(streamed);
        NSString *lots = [@"" stringByPaddingToLength:1000000 withString:@"lots" startingAtIndex:0];
        dir = Fails(ZIP(@"more", {"a.bin", lots.UTF8String, 0, 1000}), @"more than", YES);
        check(Stat(dir, @"a.bin").st_size <= 1000, @"and wrote no more than it said");
        Fails(ZIP(@"less", {"a.bin", "1", 0, 1000}), @"damaged", YES);
        Fails(ZIP(@"nothing", {"a.bin", NULL, 0, 1000}), @"damaged", YES);

        // A disk that takes no more: an error, not a success.
        signal(SIGXFSZ, SIG_IGN);
        struct rlimit was, full;
        getrlimit(RLIMIT_FSIZE, &was); full = was; full.rlim_cur = 64 << 10;
        setrlimit(RLIMIT_FSIZE, &full);
        Fails(app, @"File too large", YES);
        setrlimit(RLIMIT_FSIZE, &was);

        // Over 4 GB, with a file behind it: progress 4 to 20 times a second, and little memory.
        const int64_t size = 4300000003;
        ShackArchive *big = Open(Pack(@"big", YES, ^(struct archive *out) {
            Put(out, @"big.pak", S_IFREG | 0644, size - 3, "end", 3);
            Put(out, @"after.txt", S_IFREG | 0644, 0, "after", 5);
        }));
        check([big.sizes isEqual:(@[@(size), @5])], @"a size over 4 GB");
        __block int calls = 0;
        __block int64_t last = -1;
        uint64_t start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
        dir = New();
        NSString *why = [big unpackInto:dir progress:^BOOL(int64_t written) {
            check(written >= last && written <= size + 5, @"bytes so far");
            calls++; last = written;
            return YES;
        }];
        double seconds = (clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start) / 1e9;
        check(!why && last == size + 5, why ?: @"the last call has them all");
        check(calls >= seconds * 4 && calls <= seconds * 20 + 2, [NSString stringWithFormat:@"%d calls in %.1f s", calls, seconds]);
        NSFileHandle *file = [NSFileHandle fileHandleForReadingAtPath:[dir stringByAppendingPathComponent:@"big.pak"]];
        check([file seekToEndOfFile] == (uint64_t)size && [file seekToOffset:(uint64_t)size - 3 error:nil], @"its whole length");
        check([[file readDataToEndOfFile] isEqual:[NSData dataWithBytes:"end" length:3]] && Says(dir, @"after.txt", "after"), @"its end, and the file behind it");
        [fm removeItemAtPath:dir error:nil];
        dir = New();
        why = [big unpackInto:dir progress:^BOOL(int64_t written) { last = written; return written < 100000000; }];
        check([why isEqual:ShackArchiveStopped] && last < size && Stat(dir, @"big.pak").st_size == last, @"Stop inside it, and nothing written after");
        struct rusage used;
        getrusage(RUSAGE_SELF, &used);
        check(used.ru_maxrss < 150 << 20, [NSString stringWithFormat:@"%ld MB of memory", used.ru_maxrss >> 20]);

        // More files than a plain zip can count; and a small list of 150,000 folders, whose paths alone would fill the memory.
        Unpacked(Pack(@"many", YES, ^(struct archive *out) {
            for (int i = 0; i < 70000; i++) Put(out, [NSString stringWithFormat:@"%d/%d.txt", i / 1000, i], S_IFREG | 0644, 0, "1", 1);
        }));
        Refused(Pack(@"deeper", YES, ^(struct archive *out) {
            for (int i = 0; i < 300; i++) Put(out, [NSString stringWithFormat:@"%d/%@", i, [deep substringToIndex:1000]], S_IFDIR | 0755, 0, NULL, 0);
        }), @"damaged");
        puts("unpack ok");
    }
}
