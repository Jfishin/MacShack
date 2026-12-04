// _controlfp's denormal control as games call it (_DN_FLUSH through ucrtbase.dll and msvcrt.dll, Wine's ARM64EC builds
// here): on x86 it sets MXCSR's FTZ/DAZ, so MXCSR and the arithmetic agree. Checked: MXCSR as x86 code reads it, and
// Mathf.Epsilon (1.4e-45) * 8, after each call. Writes C:\controlfpprobe.txt.
// Build: x86_64-w64-mingw32-gcc -O1 -mwindows -static -o controlfpprobe.exe controlfpprobe.c
#include <windows.h>
#include <stdio.h>
#include <string.h>
#include <xmmintrin.h>
#define _MCW_DN 0x03000000
#define _DN_SAVE 0x00000000
#define _DN_FLUSH 0x01000000
typedef unsigned (__cdecl *controlfp_t)(unsigned, unsigned);
static FILE *out; static volatile float eps = 1.401298e-45f, eight = 8.0f;
static void check(const char *dll, const char *when, unsigned ret) {
    float r = eps * eight; unsigned u; memcpy(&u, &r, 4);
    fprintf(out, "%-12s %-34s returned %08x  mxcsr %08x  eps*8 %08x %s\n", dll, when, ret, _mm_getcsr(), u,
            u == 8 ? "(not flushing)" : "(FLUSHING)"); fflush(out);
}
int WINAPI WinMain(HINSTANCE inst, HINSTANCE prev, LPSTR cmd, int show) {
    out = fopen("C:\\controlfpprobe.txt", "w");
    const char *dlls[2] = {"ucrtbase.dll", "msvcrt.dll"};
    for (int d = 0; d < 2; d++) {
        HMODULE m = LoadLibraryA(dlls[d]);
        controlfp_t cfp = m ? (controlfp_t)GetProcAddress(m, "_controlfp") : NULL, c87 = m ? (controlfp_t)GetProcAddress(m, "_control87") : NULL;
        if (!cfp) { fprintf(out, "%s: no _controlfp\n", dlls[d]); continue; }
        check(dlls[d], "before", cfp(0, 0));
        check(dlls[d], "_controlfp(_DN_FLUSH, _MCW_DN)", cfp(_DN_FLUSH, _MCW_DN));
        unsigned mx = _mm_getcsr(); _mm_setcsr(mx | 0x8040); _mm_setcsr(mx);
        check(dlls[d], "  then MXCSR FTZ on and off", _mm_getcsr());
        check(dlls[d], "_controlfp(_DN_FLUSH, _MCW_DN) again", cfp(_DN_FLUSH, _MCW_DN));
        check(dlls[d], "_controlfp(_DN_SAVE, _MCW_DN)", cfp(_DN_SAVE, _MCW_DN));
        if (c87) { check(dlls[d], "_control87(_DN_FLUSH, _MCW_DN)", c87(_DN_FLUSH, _MCW_DN)); check(dlls[d], "_control87(_DN_SAVE, _MCW_DN)", c87(_DN_SAVE, _MCW_DN)); }
    }
    fprintf(out, "controlfpprobe ended\n"); fclose(out);
    return 0;
}
