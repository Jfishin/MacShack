#pragma once
#include <signal.h>
#include <stddef.h>

#include <sys/types.h>

// A game's own runtime on the dual-mapped JIT pool: stock (unrebuilt) Mono (Unity's libmonobdwgc, or a MonoKickstart
// program's built-in Mono) and .NET's CoreCLR. Active only when SHACK_JIT_POOL is set and the loaded Mono is not the
// dual-map rebuild (which manages the pool itself).
// The game's mmap: the runtime's code memory from the pool (its RX address) and what CoreCLR maps inside it; MAP_FAILED
// when the pool cannot hold it; NULL = not the pool's call, the caller makes it.
void *ShackTrapJITMmap(void *addr, size_t len, int prot, int flags, int fd, off_t off);
// The game's mprotect: 1 when the range is in the pool (*result is the answer), 0 = the caller makes the call.
int ShackTrapJITMprotect(void *addr, size_t len, int prot, int *result);
int ShackTrapJITOwns(const void *p);
int ShackTrapJITFault(siginfo_t *si, void *uc);  // 1 = a store into the pool was replayed on the RW alias
void ShackTrapJITHookMono(void);                 // rebinds the runtime's mem*/mprotect/icache imports when its image loads
