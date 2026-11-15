// dlsym(RTLD_DEFAULT) reaches a framework the program never linked, for every name asked, not only the first: Unity
// 2019.4 (Muck) loads Metal with NSBundle, then asks for MTLCopyAllDevices and later MTLCreateSystemDefaultDevice.
// clang -arch x86_64 check_dlsym_ondemand.c -o /tmp/c && ./ocerz -native /tmp/c   # dlsym ondemand ok
#include <dlfcn.h>
#include <stdio.h>

int main(void) {
    void *all = dlsym(RTLD_DEFAULT, "MTLCopyAllDevices");
    void *one = dlsym(RTLD_DEFAULT, "MTLCreateSystemDefaultDevice");
    if (!all || !one) { printf("dlsym ondemand FAIL: MTLCopyAllDevices %p, MTLCreateSystemDefaultDevice %p\n", all, one); return 1; }
    printf("dlsym ondemand ok\n");
    return 0;
}
