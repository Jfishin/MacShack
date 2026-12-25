// Mac check: Direct3D 12 command lists on Apple's D3DMetal (play/PlayD3DMetal.m), with a stand-in for it, built here.
//   clang -DD3DMETAL -dynamiclib host/probe/test_play_d3dmetal.m -o /tmp/D3DMetal &&
//   clang -fobjc-arc -Iplay -Ihost play/PlayD3DMetal.m host/vendor/fishhook.c host/probe/test_play_d3dmetal.m -framework Foundation -o /tmp/t && /tmp/t /tmp/D3DMetal
// Expect `play d3dmetal ok`. On macOS 27, where the real one makes its lists this way, name it instead if the Mac has it, as
// with CrossOver, and the same is asked of it:
//   /tmp/t "/Applications/CrossOver.app/Contents/SharedSupport/CrossOver/lib/apple_gptk/external/D3DMetal.framework/D3DMetal"
#import <mach/mach.h>
#ifdef D3DMETAL
// What -[MTKDeferredContextD3DMetal newCommandList] and ~MPLCommandList do for their four areas, and what other places ask for.
void standin_newCommandList(vm_address_t at[4]) {
    for (int i = 0; i < 4; i++) {
        at[i] = 0;
        vm_map(mach_task_self(), &at[i], 64 << 20, 0, VM_FLAGS_ANYWHERE, 0, 0, FALSE, 3, 3, VM_INHERIT_NONE);
    }
}
void standin_drop(vm_address_t at[4]) { for (int i = 0; i < 4; i++) vm_deallocate(mach_task_self(), at[i], 64 << 20); }
vm_address_t standin_piece(vm_size_t size) {
    vm_address_t at = 0;
    return vm_map(mach_task_self(), &at, size, 0, VM_FLAGS_ANYWHERE, 0, 0, FALSE, 3, 3, VM_INHERIT_NONE) ? 0 : at;
}
void standin_drop_piece(vm_address_t at, vm_size_t size) { vm_deallocate(mach_task_self(), at, size); }
#else
#import "PlayD3DMetal.h"
#import "vendor/fishhook.h"
#import <dlfcn.h>
#import <mach/mach_vm.h>
#import <mach-o/dyld.h>

static int gFailed;
#define CHECK(c) do { if (!(c)) { printf("FAILED line %d: %s\n", __LINE__, #c); gFailed = 1; } } while (0)
enum { kPage = 0x4000 };
static const uint64_t GB = 1ull << 30, MB = 1ull << 20;

static uint64_t gLeft;   // what this check says iOS has left
uint64_t PlayAddressesLeft(void) { return gLeft; }

static const vm_address_t kWindowsEnd = 0x7400000000;   // the engine gives Windows programs memory below it
static BOOL gFullAbove;   // as if nothing were free above it
static kern_return_t (*gMap)(vm_map_t, vm_address_t *, vm_size_t, vm_address_t, int, mem_entry_name_port_t, vm_offset_t, boolean_t, vm_prot_t, vm_prot_t, vm_inherit_t);
static kern_return_t mapUnlessFull(vm_map_t task, vm_address_t *at, vm_size_t size, vm_address_t mask, int flags, mem_entry_name_port_t object, vm_offset_t offset,
                                   boolean_t copy, vm_prot_t cur, vm_prot_t max, vm_inherit_t inheritance) {
    return gFullAbove && *at >= kWindowsEnd ? KERN_NO_SPACE : gMap(task, at, size, mask, flags, object, offset, copy, cur, max, inheritance);
}

static uint64_t mapped(void) {
    task_vm_info_data_t v = {0};
    mach_msg_type_number_t n = TASK_VM_INFO_COUNT;
    task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&v, &n);
    return v.virtual_size;
}
// What the page at `at` allows: 3 to read and write, 0 nothing, -1 when nothing is mapped there.
static int access_at(vm_address_t at) {
    mach_vm_address_t a = at;
    mach_vm_size_t s = 0;
    vm_region_basic_info_data_64_t i;
    mach_msg_type_number_t n = VM_REGION_BASIC_INFO_COUNT_64;
    mach_port_t o;
    if (mach_vm_region(mach_task_self(), &a, &s, VM_REGION_BASIC_INFO_64, (vm_region_info_t)&i, &n, &o) || a > at) return -1;
    return i.protection;
}
static uint64_t leftAfter(int lists, uint64_t left) {   // 0: they ran out
    for (int i = 0; i < 4 * lists; i++) {
        size_t s = PlayListArea(left) + kPage;
        if (left < s) return 0;
        left -= s;
    }
    return left;
}
static void fill(vm_address_t at[4], size_t size, char with) { for (int i = 0; i < 4; i++) memset((void *)at[i], with, size); }
static BOOL holds(vm_address_t at[4], size_t size, char with) {
    for (int i = 0; i < 4; i++) for (size_t b = 0; b < size; b += 1021) if (((char *)at[i])[b] != with) return NO;
    return YES;
}

// The real one: a device, then 40 lists of each kind, which must take what PlayListArea says and give all of it back.
typedef struct { uint32_t a; uint16_t b, c; uint8_t d[8]; } Guid;
#define CALL(o, i, T) ((T)(*(void ***)(o))[i])
static void real(void *h) {
    static const Guid kDevice = {0x189819f1, 0x1db6, 0x4b57, {0xbe, 0x54, 0x18, 0x21, 0x33, 0x9b, 0x85, 0xf7}},
        kAllocator = {0x6102dee4, 0xaf59, 0x4b09, {0xb9, 0x99, 0xb4, 0x4d, 0x73, 0xf0, 0x9b, 0x24}},
        kList = {0x5b160d0f, 0xac1b, 0x4185, {0x8b, 0xa8, 0xb3, 0xae, 0x42, 0xa5, 0xa4, 0x55}};
    int32_t (*create)(void *, int, const Guid *, void **) = dlsym(h, "D3D12CreateDevice");
    void *device = NULL, *allocator[40] = {0}, *list[40] = {0};
    CHECK(create && create(NULL, 0xb000, &kDevice, &device) == 0 && device);
    if (!device) return;
    for (int kind = 0; kind <= 3; kind += kind ? 1 : 2) {   // direct, compute, copy
        unsigned before = PlayListCount();
        uint64_t m = mapped();
        for (int i = 0; i < 40; i++) {
            CALL(device, 9, int32_t (*)(void *, int, const Guid *, void **))(device, kind, &kAllocator, &allocator[i]);
            CALL(device, 12, int32_t (*)(void *, unsigned, int, void *, void *, const Guid *, void **))(device, 0, kind, allocator[i], NULL, &kList, &list[i]);
            CHECK(list[i]);
        }
        double each = (double)(mapped() - m) / 40 / MB, want = 4.0 * (PlayListArea(gLeft) + kPage) / MB;
        CHECK(PlayListCount() == before + 40 && each >= want && each < want + 8);
        for (int i = 0; i < 40; i++) { CALL(list[i], 2, uint32_t (*)(void *))(list[i]); CALL(allocator[i], 2, uint32_t (*)(void *))(allocator[i]); }
        printf("kind %d: %.1f MB of addresses for a list, %u lists left of 40 when the game gives them back\n", kind, each, PlayListCount() - before);
    }
}

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc < 2) return 2;
        // The iPad with nothing else running, a game with the 48 GB block, hardly anything, a Mac.
        CHECK(PlayListArea(37 * GB) == 9 * MB + 256 * 1024);
        CHECK(PlayListArea(12 * GB) == 3 * MB);
        CHECK(PlayListArea(100 * MB) == 3 * MB && PlayListArea(0) == 3 * MB);
        CHECK(PlayListArea(100000 * GB) == 64 * MB);
        CHECK(PlayListArea(37 * GB + 12345678) % kPage == 0);
        // A draw takes 272 bytes with a new pipeline, mesh, constants and tables, and Unreal ends a list at 10,000 commands.
        CHECK(PlayListArea(0) > 10000 * 272);
        // MOTORSLICE has 426 lists after three minutes at its title (Mac). At 256 MB each the iPad's 37 GB end with the 148th.
        CHECK(leftAfter(426, 37 * GB) > 24 * GB && leftAfter(1000, 37 * GB) > 13 * GB);
        CHECK(leftAfter(426, 12 * GB) > 6 * GB);

        struct rebinding map = {"vm_map", (void *)mapUnlessFull, (void **)&gMap};   // for PlayD3DMetal.m, which is in this program
        rebind_symbols_image((void *)_dyld_get_image_header(0), _dyld_get_image_vmaddr_slide(0), &map, 1);
        gLeft = 37 * GB;
        CHECK(PlayListCount() == 0 && [PlayListReport() isEqual:@"no command lists"]);
        PlayD3DMetalWatch();
        void *h = dlopen(argv[1], RTLD_NOW);
        if (!h) { printf("%s\n", dlerror()); return 1; }
        void (*make)(vm_address_t *) = dlsym(h, "standin_newCommandList"), (*drop)(vm_address_t *) = dlsym(h, "standin_drop");
        if (!make) {
            real(h);
            if (!gFailed) puts("play d3dmetal ok");
            return gFailed;
        }
        const size_t size = PlayListArea(gLeft);
        uint64_t before = mapped();
        vm_address_t a[4], b[4], c[4];
        make(a); make(b); make(c);
        CHECK(PlayListCount() == 3);
        CHECK(mapped() - before == 12 * (size + kPage));
        for (int i = 0; i < 4; i++) {
            CHECK(a[i] >= kWindowsEnd && access_at(a[i]) == 3 && access_at(a[i] + size - 1) == 3);
            CHECK(access_at(a[i] + size) == 0);   // a list that needs more stops there, and nothing else is damaged
        }
        fill(a, size, 'a'); fill(b, size, 'b'); fill(c, size, 'c');
        CHECK(holds(a, size, 'a') && holds(b, size, 'b') && holds(c, size, 'c'));
        drop(b);   // it still says 64 MB
        CHECK(PlayListCount() == 2 && mapped() - before == 8 * (size + kPage));
        CHECK(holds(a, size, 'a') && holds(c, size, 'c'));
        gLeft = 12 * GB;   // fewer addresses left now, and those handed out go back whole all the same
        gFullAbove = YES;
        make(b);
        for (int i = 0; i < 4; i++) CHECK(b[i] && b[i] < kWindowsEnd);
        CHECK(access_at(b[0] + 3 * MB - 1) == 3 && access_at(b[0] + 3 * MB) == 0);
        memset((void *)b[2], 1, 2 * MB);
        CHECK([PlayListReport() containsString:@"3 command lists"] && [PlayListReport() containsString:@"9.2 MB of 9.2"]);
        drop(a); drop(b); drop(c);
        CHECK(PlayListCount() == 0 && mapped() == before);
        make(a);
        CHECK([PlayListReport() containsString:@"1 command list,"] && [PlayListReport() containsString:@"0.0 MB of 3.0"]);
        memset((void *)a[1], 1, 2 * MB);
        CHECK([PlayListReport() containsString:@"2.0 MB of 3.0"]);
        drop(a);
        // More at once than any game so far, then more in all than there is room to note.
        static vm_address_t many[600][4];
        for (int i = 0; i < 600; i++) make(many[i]);
        CHECK(PlayListCount() == 600 && access_at(many[599][3] + 3 * MB) == 0);
        for (int i = 0; i < 600; i++) drop(many[i]);
        for (int i = 0; i < 5000; i++) { make(a); drop(a); }
        make(a);
        CHECK(PlayListCount() == 1 && access_at(a[3] + 3 * MB) == 0);
        drop(a);
        CHECK(PlayListCount() == 0 && mapped() == before);
        // Everything else it asks for stays as it is, 64 MB for a Direct3D 11 list's data, too.
        vm_address_t (*piece)(vm_size_t) = dlsym(h, "standin_piece");
        void (*dropPiece)(vm_address_t, vm_size_t) = dlsym(h, "standin_drop_piece");
        for (int i = 0; i < 3; i++) {
            size_t s = (size_t[]){4, 64, 128}[i] * MB;
            vm_address_t p = piece(s);
            CHECK(p && access_at(p + s - 1) == 3 && mapped() - before == s);
            dropPiece(p, s);
            CHECK(mapped() == before);
        }
        if (!gFailed) puts("play d3dmetal ok");
        return gFailed;
    }
}
#endif
