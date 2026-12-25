#import "PlayD3DMetal.h"
#import "vendor/fishhook.h"
#import <dlfcn.h>
#import <mach/mach.h>
#import <mach-o/dyld.h>
#import <os/lock.h>
#import <stdatomic.h>
#import <sys/mman.h>

// MOTORSLICE (Unreal Engine 5.7) closed on the iPad 27 and 6 s after its first picture (12-25), with 4.7 of 12 GB of memory
// in use: after about 150 command lists, by calculation, iOS had no addresses left, and D3DMetal wrote to address 0 for the
// next one (MPLCommandList::BeginEncoder). On a Mac the game has 426 lists after three minutes at its title, which would be
// 107 GB of addresses, and has written to 400 KB of the fullest area.
// An area gets a 4096th of what is left, so there is room for some 2,000 lists. The least it gets holds 10,000 commands,
// Unreal's limit for a list (D3D12.MaxCommandsPerCommandList), of 300 bytes each. Measured: a draw takes 24, with a new
// pipeline, mesh, constants and tables 272, after a barrier or with a new render target 1,030. The first ones on the iPad
// have 9 MB.
enum { kAsked = 64 << 20, kLeast = 3 << 20, kPage = 0x4000, kMost = 4 * 4096 };
static struct { vm_address_t at; vm_size_t size; } gAreas[kMost];
static unsigned gEnd, gCount;   // the areas in use are before gEnd; how many there are
static os_unfair_lock gLock = OS_UNFAIR_LOCK_INIT;

size_t PlayListArea(uint64_t left) { return MAX(kLeast, MIN(kAsked, left / 4096)) & ~(size_t)(kPage - 1); }

// -[MTKDeferredContextD3DMetal newCommandList] asks for 64 MB four times. A Direct3D 11 list asks for the same in the same
// way when it holds 60 to 64 MB of textures or buffers, and needs all of it.
static BOOL isNewList(const void *caller) {
    static const void *_Atomic known;   // that one call
    Dl_info info;
    if (caller != known && dladdr(caller, &info) && info.dli_sname && strstr(info.dli_sname, "newCommandList")) known = caller;
    return caller == known;
}

// D3DMetal's vm_map.
static kern_return_t mapArea(vm_map_t task, vm_address_t *at, vm_size_t size, vm_address_t mask, int flags, mem_entry_name_port_t object,
                             vm_offset_t offset, boolean_t copy, vm_prot_t cur, vm_prot_t max, vm_inherit_t inheritance) {
    if (size != kAsked || !(flags & VM_FLAGS_ANYWHERE) || !isNewList(__builtin_return_address(0)))
        return vm_map(task, at, size, mask, flags, object, offset, copy, cur, max, inheritance);
    os_unfair_lock_lock(&gLock);
    unsigned i = 0;
    while (i < gEnd && gAreas[i].at) i++;
    if (i < kMost) size = PlayListArea(PlayAddressesLeft()) + kPage;   // no place to note more of them: as it asks
    // Above the engine's range for Windows programs' memory (up to 0x73ffff0000) while there is room. iOS takes the lowest gap,
    // so the areas filled that range, and from then on the engine searched all of it for every small block of the game's.
    *at = 0x7400000000;
    kern_return_t result = vm_map(task, at, size, mask, flags, object, offset, copy, cur, max, inheritance);
    if (result) {
        *at = 0;
        result = vm_map(task, at, size, mask, flags, object, offset, copy, cur, max, inheritance);
    }
    if (i < kMost && result == KERN_SUCCESS) {
        gAreas[i].at = *at;
        gAreas[i].size = size - kPage;
        vm_protect(task, *at + gAreas[i].size, kPage, FALSE, VM_PROT_NONE);
        gEnd = MAX(gEnd, i + 1);
        gCount++;
    }
    os_unfair_lock_unlock(&gLock);
    return result;
}

// D3DMetal's vm_deallocate: it gives an area back as the 64 MB it asked for, and what lies after ours is somebody else's.
static kern_return_t unmapArea(vm_map_t task, vm_address_t at, vm_size_t size) {
    os_unfair_lock_lock(&gLock);
    for (unsigned i = 0; at && size == kAsked && i < gEnd; i++)
        if (gAreas[i].at == at) {
            size = gAreas[i].size + kPage;
            gAreas[i].at = 0;
            gCount--;
            break;
        }
    os_unfair_lock_unlock(&gLock);
    return vm_deallocate(task, at, size);
}

static void imageAdded(const struct mach_header *header, intptr_t slide) {
    Dl_info info;
    if (!dladdr(header, &info) || !info.dli_fname || strcmp(strrchr(info.dli_fname, '/') ?: "", "/D3DMetal")) return;
    struct rebinding calls[] = {{"vm_map", (void *)mapArea, NULL}, {"vm_deallocate", (void *)unmapArea, NULL}};
    rebind_symbols_image((void *)header, slide, calls, 2);
}

void PlayD3DMetalWatch(void) { _dyld_register_func_for_add_image(imageAdded); }   // the engine loads it with the game's Direct3D

unsigned PlayListCount(void) { return gCount / 4; }

NSString *PlayListReport(void) {
    if (!os_unfair_lock_trylock(&gLock)) return @"making a command list";   // the end of a run waits for nobody
    vm_size_t most = 0, of = 1;   // the fullest area: up to the last page written to
    for (unsigned i = 0; i < gEnd; i++) {
        static char pages[kAsked / kPage];
        if (!gAreas[i].at || mincore((void *)gAreas[i].at, gAreas[i].size, pages)) continue;
        vm_size_t n = gAreas[i].size / kPage;
        while (n && !(pages[n - 1] & (MINCORE_INCORE | MINCORE_PAGED_OUT))) n--;
        if ((double)(n * kPage) / gAreas[i].size >= (double)most / of) { most = n * kPage; of = gAreas[i].size; }
    }
    unsigned lists = gCount / 4;
    os_unfair_lock_unlock(&gLock);
    if (!lists) return @"no command lists";
    return [NSString stringWithFormat:@"%u command list%s, the fullest with %.1f MB of %.1f in use", lists, lists == 1 ? "" : "s", most / 1048576.0, of / 1048576.0];
}
