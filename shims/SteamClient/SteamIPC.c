// libShackSteamClient: System V semaphores, POSIX named semaphores and POSIX shared memory for the Steam client. On iOS
// semget is a killed system call (SIGSYS: chromehtml's initializer died in tier0's CThreadSemaphore) and
// sem_open/shm_open are confined by the sandbox. steam_osx, its helper and ipcserver live in MacShack's one process, a
// game's steamclient in MacShack Play's: the POSIX kinds are files in a folder both apps reach (SHACK_STEAM_IPC, in the
// App Group; MacShack empties it before Steam starts), as every process shares them on a Mac. Steam Input's state reaches
// a game that way: with a copy per app, Oxygen Not Included never saw a button (12-30). The System V ones are tier0's own
// thread semaphores, so a table here is all they need. Only Steam's images bind to these: their libSystem imports go
// through libShackSteamClient (ShackPrep's Steam link map), whose own definitions come before its re-exports.
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <os/os_sync_wait_on_address.h>
#include <pthread.h>
#include <semaphore.h>
#include <stdatomic.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/sem.h>
#include <sys/stat.h>
#include <unistd.h>

// Which Steam image asked (logged with each shared object it opens: the client/Chromium handshake is told by them).
static const char *caller(const void *ra) {
    Dl_info info;
    if (!dladdr(ra, &info) || !info.dli_fname) return "?";
    const char *slash = strrchr(info.dli_fname, '/');
    return slash ? slash + 1 : info.dli_fname;
}
static int traceBudget = 60;   // ponytail: the first 60 opens; enough to see the start-up handshake

// --- System V semaphores: tier0 (semget(key, 1, IPC_CREAT|IPC_EXCL|0666), SETVAL, IPC_STAT, IPC_RMID, semop), steam_osx ---

enum { kIpcCreat = IPC_CREAT, kIpcExcl = IPC_EXCL, kIpcNoWait = IPC_NOWAIT, kIpcRmid = IPC_RMID, kIpcStat = IPC_STAT,
       kGetVal = GETVAL, kGetAll = GETALL, kSetVal = SETVAL, kSetAll = SETALL };
typedef struct { int used, key, nsems, mode; unsigned short *vals; } semset_t;
enum { kSets = 256 };   // ponytail: a fixed table; Steam makes a handful of semaphores
static semset_t sets[kSets];
static pthread_mutex_t semLock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t semChanged = PTHREAD_COND_INITIALIZER;

int semget(key_t key, int nsems, int flags) {
    pthread_mutex_lock(&semLock);
    int id = -1, err = 0;
    for (int i = 1; i < kSets && key; i++) if (sets[i].used && sets[i].key == key) { id = i; break; }   // key 0: IPC_PRIVATE
    if (id > 0 && (flags & kIpcCreat) && (flags & kIpcExcl)) { id = -1; err = EEXIST; }
    else if (id < 0 && key && !(flags & kIpcCreat)) err = ENOENT;
    else if (id < 0) {
        for (int i = 1; i < kSets; i++) if (!sets[i].used) { id = i; break; }
        if (id < 0) err = ENOSPC;
        else sets[id] = (semset_t){ 1, key, nsems > 0 ? nsems : 1, flags & 0777, calloc(nsems > 0 ? nsems : 1, sizeof(unsigned short)) };
    }
    pthread_mutex_unlock(&semLock);
    if (id < 0) errno = err;
    return id;
}

int semop(int id, struct sembuf *ops, size_t n) {
    pthread_mutex_lock(&semLock);
    for (;;) {
        if (id <= 0 || id >= kSets || !sets[id].used) { pthread_mutex_unlock(&semLock); errno = EINVAL; return -1; }
        semset_t *s = &sets[id];
        int ready = 1, nowait = 0;
        for (size_t i = 0; i < n; i++) {
            if (ops[i].sem_num >= s->nsems) { pthread_mutex_unlock(&semLock); errno = EFBIG; return -1; }
            int v = s->vals[ops[i].sem_num], op = ops[i].sem_op;
            if ((op < 0 && v < -op) || (op == 0 && v)) { ready = 0; nowait |= ops[i].sem_flg & kIpcNoWait; }
        }
        if (ready) break;
        if (nowait) { pthread_mutex_unlock(&semLock); errno = EAGAIN; return -1; }
        pthread_cond_wait(&semChanged, &semLock);
    }
    for (size_t i = 0; i < n; i++) sets[id].vals[ops[i].sem_num] += ops[i].sem_op;
    pthread_cond_broadcast(&semChanged);
    pthread_mutex_unlock(&semLock);
    return 0;
}

int semctl(int id, int num, int cmd, ...) {
    va_list ap;
    va_start(ap, cmd);
    long arg = va_arg(ap, long);   // union semun arrives as one 8-byte slot (unused for IPC_RMID)
    va_end(ap);
    pthread_mutex_lock(&semLock);
    if (id <= 0 || id >= kSets || !sets[id].used || ((cmd == kGetVal || cmd == kSetVal) && (num < 0 || num >= sets[id].nsems))) {
        pthread_mutex_unlock(&semLock); errno = EINVAL; return -1;
    }
    semset_t *s = &sets[id];
    int result = 0;
    switch (cmd) {
    case kGetVal: result = s->vals[num]; break;
    case kSetVal: s->vals[num] = (unsigned short)(int)arg; pthread_cond_broadcast(&semChanged); break;
    case kGetAll: memcpy((void *)arg, s->vals, s->nsems * sizeof *s->vals); break;
    case kSetAll: memcpy(s->vals, (void *)arg, s->nsems * sizeof *s->vals); pthread_cond_broadcast(&semChanged); break;
    case kIpcRmid: free(s->vals); *s = (semset_t){0}; pthread_cond_broadcast(&semChanged); break;
    case kIpcStat: {
        struct semid_ds *ds = (void *)arg;
        memset(ds, 0, sizeof *ds);
        ds->sem_perm.uid = ds->sem_perm.cuid = getuid();
        ds->sem_perm.gid = ds->sem_perm.cgid = getgid();
        ds->sem_perm.mode = (mode_t)s->mode;
        ds->sem_perm._key = s->key;
        ds->sem_nsems = (unsigned short)s->nsems;
        break;
    }
    default: break;
    }
    pthread_mutex_unlock(&semLock);
    return result;
}

// --- POSIX shared memory and named semaphores: files in $SHACK_STEAM_IPC (without it, this process' $TMPDIR) ---

static void ipcPath(char *out, size_t size, const char *kind, const char *name) {
    const char *shared = getenv("SHACK_STEAM_IPC"), *tmp = getenv("TMPDIR");
    char dir[1024];
    if (shared && *shared) strlcpy(dir, shared, sizeof dir);
    else snprintf(dir, sizeof dir, "%s/onehost-shm", tmp && *tmp ? tmp : "/tmp");
    mkdir(dir, 0700);
    size_t len = (size_t)snprintf(out, size, "%s/%s", dir, kind);
    for (const char *p = name; *p && len + 1 < size; p++) out[len++] = *p == '/' ? '_' : *p;
    out[len < size ? len : size - 1] = 0;
}
int shm_open(const char *name, int oflag, ...) {
    int mode = 0600;
    if (oflag & O_CREAT) { va_list ap; va_start(ap, oflag); mode = va_arg(ap, int); va_end(ap); }
    char path[1280];
    ipcPath(path, sizeof path, "shm", name);
    int fd = open(path, oflag, mode), e = errno;
    if (fd < 0 || traceBudget-- > 0)
        fprintf(stderr, "[SteamClient] shm_open %s (oflag 0x%x) by %s: %s\n", name, oflag, caller(__builtin_return_address(0)), fd < 0 ? strerror(e) : "ok");
    errno = e;
    return fd;
}
int shm_unlink(const char *name) {
    char path[1280];
    ipcPath(path, sizeof path, "shm", name);
    return unlink(path);
}

// A semaphore is its count in a mapped file; waiters sleep on that address, which the kernel matches across processes.
// One handle per file (the same name gives the same pointer), never unmapped: closing it under another thread's wait
// would crash where a Mac returns EBADF, and Steam makes a few dozen.
typedef struct named { ino_t ino; _Atomic(uint32_t) *count; struct named *next; } named_t;
static named_t *namedList;
static pthread_mutex_t namedLock = PTHREAD_MUTEX_INITIALIZER;
static named_t *semHandle(int fd) {   // takes fd
    struct stat st;
    named_t *n = NULL;
    pthread_mutex_lock(&namedLock);
    if (!fstat(fd, &st)) {
        for (n = namedList; n && n->ino != st.st_ino; n = n->next) {}   // a mapped file keeps its number, unlinked or not
        void *map = n ? NULL : mmap(NULL, sizeof(uint32_t), PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
        if (map && map != MAP_FAILED) {
            n = calloc(1, sizeof *n);
            *n = (named_t){ st.st_ino, map, namedList };
            namedList = n;
        }
    }
    int e = errno;
    pthread_mutex_unlock(&namedLock);
    close(fd);
    errno = e;
    return n;
}
static int semCreate(const char *path, uint32_t value) {   // appears under its name with its count already in it
    char fresh[1300];
    snprintf(fresh, sizeof fresh, "%s.XXXXXX", path);
    int fd = mkstemp(fresh);
    if (fd < 0) return -1;
    if (write(fd, &value, sizeof value) == sizeof value && !renamex_np(fresh, path, RENAME_EXCL)) return fd;
    int e = errno;
    unlink(fresh);
    close(fd);
    errno = e;
    return -1;
}
sem_t *sem_open(const char *name, int oflag, ...) {
    unsigned value = 0;
    if (oflag & O_CREAT) {
        va_list ap;
        va_start(ap, oflag);
        (void)va_arg(ap, int);   // mode
        value = va_arg(ap, unsigned);
        va_end(ap);
    }
    char path[1280];
    ipcPath(path, sizeof path, "sem", name);
    int fd;
    do {   // another process may create or unlink the name between the two calls
        fd = (oflag & O_CREAT) && (oflag & O_EXCL) ? -1 : open(path, O_RDWR);
        if (fd < 0 && (oflag & O_CREAT)) fd = semCreate(path, value);
    } while (fd < 0 && errno == EEXIST && !(oflag & O_EXCL));
    named_t *n = fd < 0 ? NULL : semHandle(fd);
    int err = n ? 0 : errno;
    if (err || traceBudget-- > 0)
        fprintf(stderr, "[SteamClient] sem_open %s (oflag 0x%x value %u) by %s: %s\n", name, oflag, value, caller(__builtin_return_address(0)), err ? strerror(err) : "ok");
    if (err) { errno = err; return SEM_FAILED; }
    return (sem_t *)n;
}
int sem_close(sem_t *sem) { (void)sem; return 0; }
int sem_unlink(const char *name) {   // open handles stay valid
    char path[1280];
    ipcPath(path, sizeof path, "sem", name);
    return unlink(path);
}
int sem_trywait(sem_t *sem) {
    _Atomic(uint32_t) *count = ((named_t *)sem)->count;
    for (uint32_t v = atomic_load(count); v;) if (atomic_compare_exchange_weak(count, &v, v - 1)) return 0;
    errno = EAGAIN;
    return -1;
}
int sem_wait(sem_t *sem) {
    while (sem_trywait(sem)) os_sync_wait_on_address(((named_t *)sem)->count, 0, sizeof(uint32_t), OS_SYNC_WAIT_ON_ADDRESS_SHARED);
    return 0;
}
int sem_post(sem_t *sem) {
    _Atomic(uint32_t) *count = ((named_t *)sem)->count;
    atomic_fetch_add(count, 1);
    os_sync_wake_by_address_any(count, sizeof(uint32_t), OS_SYNC_WAKE_BY_ADDRESS_SHARED);   // ENOENT: nobody waits
    return 0;
}
