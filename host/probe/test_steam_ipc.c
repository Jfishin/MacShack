// Mac check of libShackSteamClient's IPC (shims/SteamClient/SteamIPC.c): this binary's own definitions win.
// The last part is MacShack and MacShack Play: two processes, one SHACK_STEAM_IPC folder.
//   clang host/probe/test_steam_ipc.c shims/SteamClient/SteamIPC.c -o /tmp/t && /tmp/t
#include <assert.h>
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/wait.h>
#include <unistd.h>

struct shack_sembuf { unsigned short sem_num; short sem_op; short sem_flg; };
int semget(int, int, int);
int semop(int, struct shack_sembuf *, size_t);
int semctl(int, int, int, ...);
void *sem_open(const char *, int, ...);
int sem_wait(void *), sem_trywait(void *), sem_post(void *), sem_unlink(const char *);
int shm_open(const char *, int, ...), shm_unlink(const char *);

enum { kRounds = 20000 };
static void *taker(void *s) { for (int i = 0; i < kRounds; i++) sem_wait(s); return NULL; }
static void *poster(void *s) { for (int i = 0; i < kRounds; i++) sem_post(s); return NULL; }

// The game's side: waits for Steam's state, reads it, answers.
static int game(void) {
    void *ready, *seen;
    while ((ready = sem_open("/Evt/ready", 0)) == (void *)-1) usleep(1000);
    seen = sem_open("/Evt/seen", O_CREAT, 0600, 0);
    char *a = NULL;
    for (int i = 1; i <= kRounds; i++) {
        sem_wait(ready);
        if (!a) a = mmap(NULL, 4096, PROT_READ | PROT_WRITE, MAP_SHARED, shm_open("/Shm/pad", O_RDWR), 0);
        if (*(volatile int *)a != i) return 1;
        sem_post(seen);
    }
    return 0;
}

int main(void) {
    char dir[] = "/tmp/shack-steam-ipc.XXXXXX";
    assert(mkdtemp(dir) && !setenv("SHACK_STEAM_IPC", dir, 1));
    int id = semget(0x5754, 1, 01000 | 02000 | 0666);
    assert(id > 0 && semget(0x5754, 1, 01000 | 02000 | 0666) == -1 && errno == EEXIST);
    assert(semget(0x5754, 1, 0) == id);
    assert(semctl(id, 0, 8, 1) == 0 && semctl(id, 0, 5) == 1);                         // SETVAL, GETVAL
    struct shack_sembuf take = { 0, -1, 0 }, take_nowait = { 0, -1, 04000 }, give = { 0, 1, 0 };
    assert(semop(id, &take, 1) == 0 && semop(id, &take_nowait, 1) == -1 && errno == EAGAIN);
    assert(semop(id, &give, 1) == 0 && semctl(id, 0, 5) == 1);
    unsigned char ds[72];
    assert(semctl(id, 0, 2, ds) == 0 && *(unsigned short *)(ds + 28) == 1);            // IPC_STAT: sem_nsems
    assert(semctl(id, 0, 0) == 0 && semop(id, &give, 1) == -1 && errno == EINVAL);     // IPC_RMID

    void *s = sem_open("/steam-test", O_CREAT | O_EXCL, 0600, 0);
    assert(s != (void *)-1 && sem_open("/steam-test", O_CREAT | O_EXCL, 0600, 0) == (void *)-1 && errno == EEXIST);
    assert(sem_open("/steam-test", 0) == s);
    assert(sem_trywait(s) == -1 && errno == EAGAIN && sem_post(s) == 0 && sem_trywait(s) == 0);
    assert(sem_unlink("/steam-test") == 0 && sem_open("/steam-test", 0) == (void *)-1 && errno == ENOENT);

    int fd = shm_open("/steam-shm-test", O_CREAT | O_RDWR | O_EXCL, 0600);
    assert(fd >= 0 && ftruncate(fd, 4096) == 0);
    char *a = mmap(NULL, 4096, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    strcpy(a, "steam");
    int fd2 = shm_open("/steam-shm-test", O_RDWR);
    char *b = mmap(NULL, 4096, PROT_READ | PROT_WRITE, MAP_SHARED, fd2, 0);
    assert(!strcmp(b, "steam") && shm_unlink("/steam-shm-test") == 0);
    // a name unlinked and made again is a new semaphore; the old handle still works
    void *old = sem_open("/again", O_CREAT, 0600, 3), *again = (sem_unlink("/again"), sem_open("/again", O_CREAT, 0600, 0));
    assert(old != again && sem_trywait(old) == 0 && sem_trywait(again) == -1);
    // no post is lost between threads: four takers get exactly what four posters give
    pthread_t t[8];
    for (int i = 0; i < 8; i++) pthread_create(&t[i], NULL, i % 2 ? taker : poster, again);
    for (int i = 0; i < 8; i++) pthread_join(t[i], NULL);
    assert(sem_trywait(again) == -1 && sem_unlink("/again") == 0);

    pid_t child = fork();
    if (!child) _exit(game());
    int pad = shm_open("/Shm/pad", O_CREAT | O_RDWR, 0600);
    assert(ftruncate(pad, 4096) == 0);
    volatile int *state = mmap(NULL, 4096, PROT_READ | PROT_WRITE, MAP_SHARED, pad, 0);
    void *seen = sem_open("/Evt/seen", O_CREAT, 0600, 0), *ready = sem_open("/Evt/ready", O_CREAT | O_EXCL, 0600, 0);
    alarm(30);   // a lost wake-up between the processes hangs here
    for (int i = 1; i <= kRounds; i++) { *state = i; sem_post(ready); sem_wait(seen); }
    int status;
    assert(waitpid(child, &status, 0) == child && status == 0);
    assert(!sem_unlink("/Evt/seen") && !sem_unlink("/Evt/ready") && !shm_unlink("/Shm/pad") && rmdir(dir) == 0);   // nothing left behind
    puts("steam ipc ok");
}
