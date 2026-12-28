// clang host/probe/test_compressed.c -lcompression -o /tmp/t && /tmp/t   (expect "compressed ok")
// With files named: each one's compressed data, unpacked here, against what macOS reads. Nothing is written beside them.
#include "../ShackCompressed.c"
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <compression.h>
#include <sys/xattr.h>
#include <libkern/OSByteOrder.h>
#include <unistd.h>
#define CHECK(x) do { if (!(x)) { fprintf(stderr, "FAIL line %d: %s\n", __LINE__, #x); exit(1); } } while (0)
static bool same(int a, int b) {
    static char x[65536], y[65536];
    for (off_t at = 0;; at += sizeof x) {
        ssize_t n = pread(a, x, sizeof x, at);
        if (n != pread(b, y, sizeof y, at) || n < 0 || memcmp(x, y, (size_t)n)) return false;
        if (!n) return true;
    }
}
static int scratch(void) { char t[] = "/tmp/shack-compressed.XXXXXX"; int fd = mkstemp(t); unlink(t); return fd; }
static void decodes(const char *path, const char *want) {
    char how[256] = "";
    int out = scratch(), in = open(path, O_RDONLY), e = ShackCompressedDecode(path, out, how, sizeof how);
    if (e || !same(in, out) || (want && !strstr(how, want))) { fprintf(stderr, "FAIL %s: %d %s\n", path, e, how); exit(1); }
    close(in); close(out);
}
// The file as macOS stores it: compressed with `type`, and the kernel itself reads it back (the caller compares).
static void make(const char *path, const uint8_t *bytes, size_t size, uint32_t type) {
    enum { B = 65536, SHOW = 0x20 };
    bool zlib = type == 3 || type == 4, fse = type == 11 || type == 12, small = type == 3 || type == 7 || type == 11;
    uint32_t blocks = (uint32_t)((size + B - 1) / B), first = zlib ? 0x104 + 4 + blocks * 8 : 4 * (blocks + 1), at = first;
    uint8_t *fork = calloc(1, first + (size_t)blocks * (B + 1) + 64), *one = malloc(B * 2);
    uint32_t *table = (uint32_t *)(fork + (zlib ? 0x104 : 0));
    uint8_t head[4096] = "fpmc";
    memcpy(head + 4, &type, 4); memcpy(head + 8, &(uint64_t){size}, 8);
    size_t inlined = 0;
    for (uint32_t i = 0; i < blocks; i++) {
        size_t n = i + 1 < blocks ? B : size - (size_t)i * B;
        const uint8_t *in = bytes + (size_t)i * B;
        size_t got = compression_encode_buffer(one + 2, B, in, n, NULL, zlib ? COMPRESSION_ZLIB : fse ? COMPRESSION_LZFSE : (compression_algorithm)0x900 /* LZVN alone */);
        uint8_t *from = one + 2;
        if (zlib && got) {                                      // zlib's header and checksum round the bare stream
            uint32_t s1 = 1, s2 = 0;
            for (size_t k = 0; k < n; k++) { s1 = (s1 + in[k]) % 65521; s2 = (s2 + s1) % 65521; }
            one[0] = 0x78; one[1] = 0x5e; from = one;
            uint8_t sum[4] = {s2 >> 8, s2 & 255, s1 >> 8, s1 & 255};
            memcpy(one + 2 + got, sum, 4); got += 6;
        }
        if (!got || got > n) { from = one; one[0] = zlib || fse ? 0xff : 0x06; memcpy(one + 1, in, n); got = n + 1; }
        if (small) { memcpy(head + 16, from, got); inlined = got; break; }
        memcpy(fork + at, from, got);
        if (zlib) { table[0] = blocks; table[1 + i * 2] = at - 0x104; table[2 + i * 2] = (uint32_t)got; }
        else { table[i] = at; table[i + 1] = at + (uint32_t)got; }
        at += (uint32_t)got;
    }
    if (zlib) { uint32_t h[4] = {OSSwapHostToBigInt32(0x100), OSSwapHostToBigInt32(at), OSSwapHostToBigInt32(at - 0x100), OSSwapHostToBigInt32(50)};
                memcpy(fork, h, 16); uint32_t n = OSSwapHostToBigInt32(at - 0x104); memcpy(fork + 0x100, &n, 4);
                static const uint8_t map[50] = {[25] = 0x1c, [27] = 0x32, [30] = 'c', 'm', 'p', 'f', 0, 0, 0, 0x0a, 0, 1, 0xff, 0xff};    // the resource map
                memcpy(fork + at, map, 50); at += 50; }
    int fd = open(path, O_CREAT | O_TRUNC | O_WRONLY, 0644);
    CHECK(fd >= 0 && !fsetxattr(fd, "com.apple.decmpfs", head, 16 + inlined, 0, SHOW));
    if (!small) CHECK(!fsetxattr(fd, XATTR_RESOURCEFORK_NAME, fork, at, 0, SHOW));
    CHECK(!fchflags(fd, UF_COMPRESSED));
    close(fd); free(fork); free(one);
}
// A drive that fails at one block, whatever the size asked for; or only when a read begins there.
static bool gOnlyStart;
static ssize_t broken(int fd, void *to, size_t n, off_t at) {
    enum { BAD = 131072 };
    if (gOnlyStart ? at == BAD : at < BAD + 65536 && at + (off_t)n > BAD) { errno = EINVAL; return -1; }
    return pread(fd, to, n, at);
}
int main(int argc, char **argv) {
    if (argc > 1) { for (int i = 1; i < argc; i++) for (gFirstWay = 0; gFirstWay < 3; gFirstWay++) decodes(argv[i], NULL); printf("%d files the same\n", argc - 1); return 0; }
    char dir[] = "/tmp/shack-compressed.XXXXXX", a[256], b[256], how[256];
    CHECK(mkdtemp(dir));
    snprintf(a, sizeof a, "%s/plain", dir); snprintf(b, sizeof b, "%s/packed", dir);
    struct stat info;
    static uint8_t bytes[700001];
    // text that packs well, bytes that don't (blocks stored as they are), an exact number of blocks, a file inside the attribute
    size_t sizes[] = {700001, 300000, 131072, 3000};
    uint32_t types[] = {4, 8, 12, 3, 7, 11};
    for (int i = 0; i < 4; i++) for (int k = 0; k < 6; k++) {
        if ((i == 3) != (k > 2)) continue;
        for (size_t j = 0; j < sizes[i]; j++) bytes[j] = i == 1 ? (uint8_t)arc4random() : (uint8_t)("a line of a game script\n"[j % 24] + (j / 5000) % 3);
        int fd = open(a, O_CREAT | O_TRUNC | O_WRONLY, 0644);
        CHECK(write(fd, bytes, sizes[i]) == (ssize_t)sizes[i]);
        close(fd);
        make(b, bytes, sizes[i], types[k]);
        CHECK(!stat(a, &info) && !ShackCompressedIs(a, &info));
        CHECK(!stat(b, &info) && (size_t)info.st_size == sizes[i] && ShackCompressedIs(b, &info));
        info.st_flags = 0;                                      // a file system that leaves the flag out
        CHECK(ShackCompressedIs(b, &info) || info.st_blocks * 512 >= info.st_size);
        bool whole = false;
        int out = scratch(), in = open(a, O_RDONLY);
        if (ShackCompressedUnpack(b, out, &whole, how, sizeof how) || !whole || !same(in, out)) {     // macOS reads what make() wrote
            fprintf(stderr, "FAIL type %u, %zu bytes: %s\n", types[k], sizes[i], how);
            exit(1);
        }
        close(in); close(out);
        if (sizes[i] > 200000) for (int only = 0; only < 2; only++) {           // a block that fails is got another way
            gRead = broken; gOnlyStart = only;
            in = open(a, O_RDONLY); out = scratch();
            int e = ShackCompressedUnpack(b, out, &whole, how, sizeof how);
            gRead = pread;
            if (e || whole || !same(in, out) || !strstr(how, only ? "at 131072; read from 4 KB before" : "at 131072; read mapped")) { fprintf(stderr, "FAIL %d %s\n", e, how); exit(1); }
            close(in); close(out);
        }
        const char *ways[] = {"fork", ", attribute", "whole attribute"};
        for (gFirstWay = 0; gFirstWay < 3; gFirstWay++) decodes(b, i == 3 ? "inline" : ways[gFirstWay]);
        unlink(b);
    }
    CHECK(ShackCompressedDecode(a, scratch(), how, sizeof how) && strstr(how, "no compression attribute"));
    int fd = open(b, O_CREAT | O_RDWR, 0600);                   // smaller on disk, and an ordinary file all the same
    CHECK(fd >= 0 && !ftruncate(fd, 1 << 24) && !stat(b, &info) && info.st_blocks * 512 < info.st_size && !ShackCompressedIs(b, &info));
    unlink(a); unlink(b); rmdir(dir);
    puts("compressed ok");
}
