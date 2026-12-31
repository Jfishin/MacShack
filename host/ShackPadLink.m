#import "ShackPadLink.h"
#import "../shims/IOKit/ShackPadState.h"
#import <dlfcn.h>

static ShackPadLink *_Atomic gPage;   // one page for the process's life; NULL until a game asked for it
static atomic_bool gOn, gSteamKnows;

mach_port_t ShackPadLinkPort(void) {
    void (*setLink)(const ShackPadLink *, BOOL (^)(void)) = (void (*)(const ShackPadLink *, BOOL (^)(void)))dlsym(RTLD_DEFAULT, "ShackHIDSetLink");
    if (!setLink) return MACH_PORT_NULL;   // no Steam in this process yet
    static mach_port_t entry;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        vm_address_t page = 0;
        memory_object_size_t size = vm_page_size;
        if (vm_allocate(mach_task_self(), &page, vm_page_size, VM_FLAGS_ANYWHERE) != KERN_SUCCESS) return;
        if (mach_make_memory_entry_64(mach_task_self(), &size, page, VM_PROT_READ | VM_PROT_WRITE, &entry, MACH_PORT_NULL) == KERN_SUCCESS)
            atomic_store(&gPage, (ShackPadLink *)page);
    });
    ShackPadLink *page = atomic_load(&gPage);
    if (!page || mach_port_mod_refs(mach_task_self(), entry, MACH_PORT_RIGHT_SEND, 1) != KERN_SUCCESS) return MACH_PORT_NULL;
    ShackPadLinkWrite(page, NULL, 0, 0);   // nothing of an earlier game's
    atomic_store(&gOn, true);
    setLink(page, ^BOOL { return atomic_load(&gSteamKnows); });
    return entry;
}

void ShackPadLinkEnd(void) {
    if (!atomic_exchange(&gOn, false)) return;
    void (*setLink)(const ShackPadLink *, BOOL (^)(void)) = (void (*)(const ShackPadLink *, BOOL (^)(void)))dlsym(RTLD_DEFAULT, "ShackHIDSetLink");
    if (setLink) setLink(NULL, nil);
}

BOOL ShackPadLinkGameInFront(void) {
    PadInput pads[kPadLinkPads];
    int n = kPadLinkOff;
    if (atomic_load(&gOn)) while ((n = ShackPadLinkRead(atomic_load(&gPage), pads, ShackPadLinkNow())) == kPadLinkBusy) usleep(100);
    return n != kPadLinkOff;
}

void ShackPadLinkSteamKnows(BOOL game) { atomic_store(&gSteamKnows, game); }
