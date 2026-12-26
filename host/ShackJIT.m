#import "ShackJIT.h"
#import <mach/mach.h>
#import <mach/vm_map.h>
#import <sys/mman.h>
#import <pthread.h>
#import <unistd.h>
#import <signal.h>
#import <string.h>
#import <libkern/OSCacheControl.h>

// StikDebug JIT26 brk protocol (upstream StikJIT's INTEGRATION.md / Madeira, reimplemented here):
//   brk #0xf00d with x16 = command. x16=1 -> JIT26PrepareRegion(x0=addr|0, x1=len)
//   returns prepared RX addr in x0 (if x0==0 the debugger allocates and returns it).
//   x16=0 -> JIT26Detach. Regions prepared AFTER detach are impossible.
// On TXM only pages the attached debugger writes to become executable; mmap(MAP_JIT)/
// mprotect(PROT_EXEC) do not yield exec pages on their own.

#ifndef CS_OPS_STATUS
#define CS_OPS_STATUS 0
#endif
#ifndef CS_DEBUGGED
#define CS_DEBUGGED 0x10000000
#endif
extern int csops(pid_t pid, unsigned int ops, void *useraddr, size_t usersize);

#define JIT_PAGE 0x4000          // iOS 16 KB pages

static _Thread_local volatile sig_atomic_t g_missed_protocol;

// ---- brk protocol --------------------------------------------------------
// SIGTRAP without a debugger would kill us; the handler skips the brk (pc+=4)
// and zeroes x0 so PrepareRegion "returns" 0. When StikDebug is attached the
// Mach exception is caught by the debugger before it ever becomes a signal.
static void sigtrap_handler(int sig, siginfo_t *info, void *ctx) {
    (void)sig; (void)info;
    ucontext_t *uc = (ucontext_t *)ctx;
    if (*(const uint32_t *)uc->uc_mcontext->__ss.__pc != 0xd43e01a0 ||
        uc->uc_mcontext->__ss.__x[16] > 1) {
        signal(sig, SIG_DFL);
        raise(sig);
        return;
    }
    g_missed_protocol++;
    uc->uc_mcontext->__ss.__pc += 4;
    uc->uc_mcontext->__ss.__x[0] = 0;
}

__attribute__((noinline, optnone))
static void *jit_prepare(void *addr, size_t len) {
    register void *x0 __asm__("x0") = addr;
    register size_t x1 __asm__("x1") = len;
    __asm__ volatile("mov x16, #1\n\tbrk #0xf00d\n" : "+r"(x0) : "r"(x1) : "x16", "memory");
    return x0;
}
__attribute__((noinline, optnone))
static void jit_detach(void) {
    __asm__ volatile("mov x16, #0\n\tbrk #0xf00d\n" ::: "x16", "memory");
}

static int page_protection(const char *tag, void *ptr) {
    vm_address_t address = (vm_address_t)ptr;
    vm_size_t size = 0;
    natural_t depth = 0;
    vm_region_submap_info_data_64_t info;
    mach_msg_type_number_t count = VM_REGION_SUBMAP_INFO_COUNT_64;
    kern_return_t kr = vm_region_recurse_64(mach_task_self(), &address, &size, &depth,
                                           (vm_region_recurse_info_t)&info, &count);
    if (kr != KERN_SUCCESS || address > (vm_address_t)ptr) {
        NSLog(@"[ShackJIT] %s: region query failed kr=%d", tag, kr);
        return -1;
    }
    NSLog(@"[ShackJIT] %s: addr=%p prot=0x%x max=0x%x", tag, ptr, info.protection, info.max_protection);
    return info.protection;
}

// ---- JIT pool for a Mono guest ------------------------------------------
// One debugger-prepared RX region plus a vm_remap RW alias (the model that passed 20/20 rewrites,
// 10 of them after detach). The patched Unity Mono (mono-codeman.c) reads SHACK_JIT_POOL="rx,rw,size"
// and writes code through rw while executing and relocating against rx.
BOOL ShackJITPoolSetup(size_t bytes) { return ShackJITPoolSetupAvoiding(bytes, 0, 0); }

BOOL ShackJITPoolSetupAvoiding(size_t bytes, uintptr_t avoid, size_t avoidLength) {
    unsetenv("SHACK_JIT_POOL");
    if (bytes < (16u << 20) || bytes > (1024u << 20) || bytes % JIT_PAGE) return NO;   // macshack-jit.js prepares <= 1 GB
    uint32_t flags = 0; csops(getpid(), CS_OPS_STATUS, &flags, sizeof flags);
    for (int i = 0; i < 360 && !(flags & CS_DEBUGGED); i++) {   // 180 s: after a reboot the helper first downloads + mounts the DDI
        usleep(500 * 1000); flags = 0; csops(getpid(), CS_OPS_STATUS, &flags, sizeof flags);
    }
    // fprintf, not NSLog: the NSLog from this queue never reached the game log on device (2026-09-25).
    if (!(flags & CS_DEBUGGED)) { fprintf(stderr, "[ShackJIT] pool: no debugger within 180 s (csops=0x%x); Mono gets no executable memory\n", flags); return NO; }
    struct sigaction sa, oldTrap; memset(&sa, 0, sizeof sa);
    sa.sa_flags = SA_SIGINFO; sa.sa_sigaction = sigtrap_handler;
    sigaction(SIGTRAP, &sa, &oldTrap);
    g_missed_protocol = 0;
    vm_address_t held = avoid;
    kern_return_t hold = avoidLength ? vm_allocate(mach_task_self(), &held, avoidLength, VM_FLAGS_FIXED) : KERN_FAILURE;
    void *rx = jit_prepare(NULL, bytes);
    if (hold == KERN_SUCCESS) vm_deallocate(mach_task_self(), held, avoidLength);
    vm_address_t rw = 0; vm_prot_t cur = 0, max = 0; kern_return_t kr = KERN_FAILURE;
    if (rx && !g_missed_protocol) {
        kr = vm_remap(mach_task_self(), &rw, bytes, 0, VM_FLAGS_ANYWHERE,
                      mach_task_self(), (vm_address_t)rx, FALSE, &cur, &max, VM_INHERIT_NONE);
        if (kr == KERN_SUCCESS) kr = vm_protect(mach_task_self(), rw, bytes, FALSE, VM_PROT_READ | VM_PROT_WRITE);
    }
    BOOL ok = rx && !g_missed_protocol && kr == KERN_SUCCESS &&
              page_protection("pool.RX", rx) == (PROT_READ | PROT_EXEC) &&
              page_protection("pool.RW", (void *)rw) == (PROT_READ | PROT_WRITE);
    if (ok) {
        char v[80]; snprintf(v, sizeof v, "%llx,%llx,%zx", (unsigned long long)(uintptr_t)rx, (unsigned long long)rw, bytes);
        setenv("SHACK_JIT_POOL", v, 1);
    }
    if (!g_missed_protocol) jit_detach();
    sigaction(SIGTRAP, &oldTrap, NULL);
    fprintf(stderr, "[ShackJIT] pool %s: rx=%p rw=%p size=%zu kr=%d protocol-misses=%d csops=0x%x\n", ok ? "ready" : "FAILED",
            rx, (void *)rw, bytes, kr, g_missed_protocol, flags);
    return ok;
}

NSString *ShackJITCheck(size_t mb) {
    CFAbsoluteTime start = CFAbsoluteTimeGetCurrent();
    if (!ShackJITPoolSetup(mb << 20)) return [NSString stringWithFormat:@"JIT: no pool after %.0f s\n", CFAbsoluteTimeGetCurrent() - start];
    unsigned long long rx = 0, rw = 0, size = 0;
    sscanf(getenv("SHACK_JIT_POOL") ?: "", "%llx,%llx,%llx", &rx, &rw, &size);
    static const uint32_t ret42[2] = {0x52800540, 0xd65f03c0}, ret99[2] = {0x52800c60, 0xd65f03c0};   // mov w0,#n; ret
    int (*fn)(void) = (int (*)(void))(uintptr_t)rx;
    memcpy((void *)(uintptr_t)rw, ret42, sizeof ret42); sys_icache_invalidate((void *)(uintptr_t)rx, sizeof ret42);
    int first = fn();
    memcpy((void *)(uintptr_t)rw, ret99, sizeof ret99); sys_icache_invalidate((void *)(uintptr_t)rx, sizeof ret99);
    int second = fn();
    return [NSString stringWithFormat:@"JIT: %llu MB pool rx 0x%llx rw 0x%llx in %.1f s; ran %d then %d after rewrite (%@)\n",
            size >> 20, rx, rw, CFAbsoluteTimeGetCurrent() - start, first, second,
            first == 42 && second == 99 ? @"ok" : @"WRONG"];
}
