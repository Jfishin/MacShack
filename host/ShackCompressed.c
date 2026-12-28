// The ways to a compressed file's bytes on an external drive: other reads for a block that fails, then its compressed data (an
// attribute and the resource fork), unpacked here. The layout is XNU's (bsd/sys/decmpfs.h) and AppleFSCompression's resource forks.
#include "ShackCompressed.h"
#include <compression.h>
#include <errno.h>
#include <fcntl.h>
#include <libkern/OSByteOrder.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <mach/mach.h>
#include <sys/attr.h>
#include <sys/mman.h>
#include <sys/mount.h>
#include <sys/xattr.h>
#include <unistd.h>

enum { BLOCK = 65536, SHOW = 0x20 /* XATTR_SHOWCOMPRESSION: else the kernel hides both attributes */ };
#define ATTRIBUTE "com.apple.decmpfs"

bool ShackCompressedIs(const char *path, const struct stat *info) {
    if (!S_ISREG(info->st_mode) || !info->st_size) return false;
    if (info->st_flags & UF_COMPRESSED) return true;
    // A drive's file system may leave the flag out. Smaller on disk than it is: compressed, sparse, or a drive that doesn't say.
    if (info->st_blocks * 512 >= info->st_size) return false;
    if (getxattr(path, ATTRIBUTE, NULL, 0, 0, SHOW) > 0) return true;
    int fd = open(path, O_RDONLY);
    if (fd < 0) return false;
    char *piece = malloc(BLOCK);
    bool fails = false;
    for (int i = 0; i < 3 && !fails; i++) fails = pread(fd, piece, BLOCK, i * (info->st_size / 3)) < 0 && errno != ENXIO;
    free(piece);
    close(fd);
    return fails;
}

static int put(int out, const void *bytes, size_t n) {
    for (ssize_t w; n; bytes = (const char *)bytes + w, n -= (size_t)w)
        if ((w = write(out, bytes, n)) <= 0) return w < 0 ? errno : EIO;
    return 0;
}

// MARK: the compressed data
typedef struct { const char *path; int fd; uint8_t *all; size_t size; const char *way; } Fork;

static bool forkRead(Fork *f, void *to, size_t n, uint64_t at) {
    if (at > f->size || n > f->size - at) { errno = EINVAL; return false; }
    if (f->all) { memcpy(to, f->all + at, n); return true; }
    for (size_t got = 0; got < n;) {
        ssize_t r = f->fd >= 0 ? pread(f->fd, (char *)to + got, n - got, (off_t)(at + got))
                               : getxattr(f->path, XATTR_RESOURCEFORK_NAME, (char *)to + got, n - got, (uint32_t)(at + got), SHOW);
        if (r <= 0) { if (!r) errno = EIO; return false; }
        got += (size_t)r;
    }
    return true;
}
// As a file of its own, as an attribute read in pieces, or as one read whole: whichever this drive's file system knows.
static int gFirstWay;      // the test tries each
static bool forkOpen(Fork *f) {
    char named[PATH_MAX], end;
    struct stat info;
    snprintf(named, sizeof named, "%s/..namedfork/rsrc", f->path);
    f->way = "fork";
    if (gFirstWay < 1 && (f->fd = open(named, O_RDONLY)) >= 0) {
        if (!fstat(f->fd, &info) && info.st_size) { f->size = (size_t)info.st_size; if (forkRead(f, &end, 1, f->size - 1)) return true; }
        close(f->fd);
        f->fd = -1;
    }
    ssize_t size = getxattr(f->path, XATTR_RESOURCEFORK_NAME, NULL, 0, 0, SHOW);
    if (size <= 0) { if (!size) errno = ENOATTR; return false; }
    f->size = (size_t)size;
    f->way = "attribute";
    if (gFirstWay < 2 && forkRead(f, &end, 1, f->size - 1)) return true;
    f->way = "whole attribute";
    if (!(f->all = malloc(f->size))) return false;
    if (getxattr(f->path, XATTR_RESOURCEFORK_NAME, f->all, f->size, 0, SHOW) == size) return true;
    int e = errno;
    free(f->all);
    f->all = NULL;
    errno = e;
    return false;
}

// One block, at most 64 KB unpacked. A block that did not get smaller is stored as it is, after one byte that says so.
static bool block(int kind, const uint8_t *in, size_t n, uint8_t *to, size_t want, uint8_t *work) {
    bool plain = n && (kind == COMPRESSION_ZLIB ? (in[0] & 0x0f) == 0x0f : kind == COMPRESSION_LZFSE ? in[0] == 0xff : in[0] == 0x06);
    if (plain) { if (n - 1 != want) return false; memcpy(to, in + 1, want); return true; }
    if (kind == COMPRESSION_ZLIB) return n > 2 && compression_decode_buffer(to, want, in + 2, n - 2, NULL, COMPRESSION_ZLIB) == want;   // after zlib's header
    if (kind == COMPRESSION_LZFSE) return compression_decode_buffer(to, want, in, n, NULL, COMPRESSION_LZFSE) == want;
    // LZVN: Apple's library reads it as a block inside LZFSE's format.
    uint32_t head[3] = {OSSwapHostToLittleInt32(0x6e787662) /* bvxn */, OSSwapHostToLittleInt32((uint32_t)want), OSSwapHostToLittleInt32((uint32_t)n)};
    memcpy(work, head, 12);
    memcpy(work + 12, in, n);
    memcpy(work + 12 + n, "bvx$", 4);
    return compression_decode_buffer(to, want, work, n + 16, NULL, COMPRESSION_LZFSE) == want;
}

int ShackCompressedDecode(const char *path, int out, char *how, size_t room) {
    enum { LZVN = -1 };
    struct stat info;
    if (stat(path, &info)) return errno;
    uint8_t head[4096];
    ssize_t n = getxattr(path, ATTRIBUTE, head, sizeof head, 0, SHOW);
    int noHead = n < 0 ? errno : 0;
    uint32_t type = 0;
    uint64_t size = (uint64_t)info.st_size;
    if (n >= 16) { memcpy(&type, head + 4, 4); type = OSSwapLittleToHostInt32(type); memcpy(&size, head + 8, 8); size = OSSwapLittleToHostInt64(size); }
    int kind = type == 3 || type == 4 ? COMPRESSION_ZLIB : type == 11 || type == 12 ? COMPRESSION_LZFSE : LZVN;
    if (type && kind == LZVN && type != 7 && type != 8 && type != 1) { snprintf(how, room, "compression type %u is not known", type); return ENOTSUP; }
    uint8_t *to = malloc(BLOCK), *in = malloc(BLOCK * 2), *work = malloc(BLOCK * 2 + 16), *table = NULL;
    Fork fork = {.path = path, .fd = -1, .way = "none"};
    int e = 0;
    if (type == 1 || type == 3 || type == 7 || type == 11) {      // a small file: inside the attribute
        size_t have = (size_t)n - 16;
        fork.way = "inline";
        if (size > BLOCK || !(type == 1 ? have == size && memcpy(to, head + 16, have) : block(kind, head + 16, have, to, (size_t)size, work))) e = EBADMSG;
        else e = put(out, to, (size_t)size);
    } else if (!forkOpen(&fork)) e = errno ?: EIO;
    else {
        // zlib: a resource with a count, then each block's place and length; the others: the blocks' places, then the end.
        uint64_t blocks = (size + BLOCK - 1) / BLOCK, base = kind == COMPRESSION_ZLIB ? 0x104 : 0;
        size_t length = kind == COMPRESSION_ZLIB ? 4 + blocks * 8 : 4 * (blocks + 1);
        table = blocks < 1 << 24 ? malloc(length) : NULL;
        if (!table || !forkRead(&fork, table, length, base)) e = errno ?: ENOMEM;
        const uint32_t *t = (const uint32_t *)table;
        if (!e && kind != COMPRESSION_ZLIB && OSSwapLittleToHostInt32(t[0]) != length) e = EBADMSG;
        if (!e && kind == COMPRESSION_ZLIB && OSSwapLittleToHostInt32(t[0]) != blocks) e = EBADMSG;
        for (uint64_t i = 0; i < blocks && !e; i++) {
            uint64_t at, part;
            if (kind == COMPRESSION_ZLIB) { at = base + OSSwapLittleToHostInt32(t[1 + i * 2]); part = OSSwapLittleToHostInt32(t[2 + i * 2]); }
            else { at = OSSwapLittleToHostInt32(t[i]); part = OSSwapLittleToHostInt32(t[i + 1]) - at; }
            size_t want = i + 1 < blocks ? BLOCK : (size_t)(size - i * BLOCK);
            if (part > BLOCK * 2) e = EBADMSG;
            else if (!forkRead(&fork, in, (size_t)part, at)) e = errno ?: EIO;
            else if (!block(kind, in, (size_t)part, to, want, work)) {
                // Without its attribute the type is a guess: the other one with this layout.
                if (!i && !type && kind == LZVN && block(COMPRESSION_LZFSE, in, (size_t)part, to, want, work)) kind = COMPRESSION_LZFSE;
                else e = EBADMSG;
            }
            if (!e) e = put(out, to, want);
        }
    }
    if (fork.fd >= 0) close(fork.fd);
    free(fork.all); free(table); free(work); free(in); free(to);
    if (type) snprintf(how, room, "compression type %u, %s%s%s", type, fork.way, e ? ": " : "", e ? strerror(e) : "");
    else snprintf(how, room, "no compression attribute (%s), %s%s%s", strerror(noHead), fork.way, e ? ": " : "", e ? strerror(e) : "");
    return e;
}

// MARK: a block the ordinary read fails on
// iPadOS 27.2 gives Palworld's libdiscord_partner_sdk.dylib up to 1310720, a block's start, then EINVAL. Each way asks its file
// system differently for the same block; the log says which one got it.
static ssize_t (*gRead)(int, void *, size_t, off_t) = pread;      // the test's
static int across(int fd, uint8_t *to, size_t n, off_t at, off_t from, size_t size) {      // in one read that begins before it
    if (from < 0 || from == at) return EDOM;
    uint8_t *all = malloc(size);
    ssize_t got = gRead(fd, all, size, from);
    int e = got < 0 ? errno : got < (at - from) + (ssize_t)n ? EIO : 0;
    if (!e) memcpy(to, all + (at - from), n);
    free(all);
    return e;
}
static int pieces(int fd, uint8_t *to, size_t n, off_t at, size_t piece) {
    for (size_t got = 0; got < n;) {
        ssize_t r = gRead(fd, to + got, piece < n - got ? piece : n - got, at + (off_t)got);
        if (r <= 0) return r ? errno : EIO;
        got += (size_t)r;
    }
    return 0;
}
static int mapped(int fd, uint8_t *to, size_t n, off_t at) {      // through the kernel's copy, so a page that can't come is an error, no crash
    void *map = mmap(NULL, n, PROT_READ, MAP_PRIVATE, fd, at);
    if (map == MAP_FAILED) return errno;
    vm_size_t got = 0;
    kern_return_t kr = vm_read_overwrite(mach_task_self(), (vm_address_t)map, n, (vm_address_t)to, &got);
    munmap(map, n);
    return kr || got != n ? EIO : 0;
}
static const char *const kWays[] = {"4 KB pieces", "512 byte pieces", "from 4 KB before", "from the block before", "1 MB around", "mapped"};
enum { WAYS = sizeof kWays / sizeof *kWays };
static int byWay(int way, int fd, uint8_t *to, size_t n, off_t at) {
    switch (way) {
        case 0: return pieces(fd, to, n, at, 4096);
        case 1: return pieces(fd, to, n, at, 512);
        case 2: return across(fd, to, n, at, at - 4096, n + 4096);
        case 3: return across(fd, to, n, at, at - BLOCK, n + BLOCK);
        case 4: return across(fd, to, n, at, at & ~(off_t)0xfffff, 1 << 20);
        default: return mapped(fd, to, n, at);
    }
}

int ShackCompressedUnpack(const char *path, int out, bool *whole, char *how, size_t room) {
    *whole = false;
    int fd = open(path, O_RDONLY), direct = open(path, O_RDONLY);
    struct stat info;
    int e = fd < 0 || direct < 0 || fstat(fd, &info) ? errno : 0, first = 0, tried[WAYS] = {0}, good = -1;
    if (e) { if (fd >= 0) close(fd); if (direct >= 0) close(direct); snprintf(how, room, "open: %s", strerror(e)); return e; }
    fcntl(direct, F_NOCACHE, 1);
    fcntl(direct, F_RDAHEAD, 0);
    uint8_t *buffer = calloc(1, BLOCK);
    size_t bad = 0, lost = 0;
    char where[160] = "";
    for (off_t at = 0; !e && at < info.st_size; at += BLOCK) {
        size_t n = info.st_size - at < BLOCK ? (size_t)(info.st_size - at) : BLOCK;
        int why = pieces(fd, buffer, n, at, BLOCK);
        if (why) {
            if (!first) first = why;
            if (bad++ < 6) snprintf(where + strlen(where), sizeof where - strlen(where), " %lld", (long long)at);
            why = good >= 0 ? byWay(good, direct, buffer, n, at) : why;
            if (why && lost < 4) for (int way = 0; way < WAYS && why; way++) if (!(why = tried[way] = byWay(way, direct, buffer, n, at))) good = way;
            if (why) { lost++; continue; }       // on to the next: the log gets the whole picture
        }
        if (!lost) e = put(out, buffer, n);
    }
    free(buffer);
    close(fd);
    close(direct);
    if (e) { snprintf(how, room, "%s", strerror(e)); return e; }      // no room here, not the drive
    *whole = !first;
    if (!first) { snprintf(how, room, "read whole"); return 0; }
    size_t blocks = (size_t)((info.st_size + BLOCK - 1) / BLOCK);
    int used = snprintf(how, room, "%s in %zu of %zu blocks, at%s", strerror(first), bad, blocks, where);
    if (!lost) { snprintf(how + used, room - (size_t)used, "; read %s", kWays[good]); return 0; }
    used += snprintf(how + used, room - (size_t)used, "; %zu lost (", lost);
    for (int way = 0; way < WAYS && used < (int)room; way++) used += snprintf(how + used, room - (size_t)used, "%s%s %d", way ? ", " : "", kWays[way], tried[way]);
    if (ftruncate(out, 0) || lseek(out, 0, SEEK_SET)) return errno;
    char then[160] = "";
    e = ShackCompressedDecode(path, out, then, sizeof then);
    if (used < (int)room) used += snprintf(how + used, room - (size_t)used, "); %s", then);
    if (e && used < (int)room) {                 // what this file system says about it at all
        char names[256] = "";
        ssize_t with = listxattr(path, names, sizeof names, SHOW), without = listxattr(path, NULL, 0, 0);
        for (ssize_t i = 0; i + 1 < with; i++) if (!names[i]) names[i] = ' ';
        struct attrlist ask = {.bitmapcount = ATTR_BIT_MAP_COUNT, .fileattr = ATTR_FILE_RSRCLENGTH | ATTR_FILE_RSRCALLOCSIZE};
        struct __attribute__((packed)) { uint32_t length; off_t size, room; } fork = {0};
        int no = getattrlist(path, &ask, &fork, sizeof fork, 0) ? errno : 0;
        struct statfs fs = {0};
        statfs(path, &fs);
        snprintf(how + used, room - (size_t)used, "; %s, flags %x, %lld bytes on disk, attributes %zd (%zd) %s, fork %lld (%d)", fs.f_fstypename, info.st_flags,
                 (long long)info.st_blocks * 512, with, without, with > 0 ? names : "", (long long)fork.size, no);
    }
    return e;
}
