// Denormal floats under FEX, as Unity's Mathf.Approximately(0, 0) needs them: Mathf.Epsilon (1.4e-45, the smallest
// denormal) times 8 must be 1.12e-44 (bits 0x00000008) with MXCSR's FTZ and DAZ off, so 0 < Epsilon * 8 holds. Checked
// at start, after an exception has been raised and handled (OutputDebugString raises one), and after MXCSR is set.
// Writes C:\denormprobe.txt. Build: x86_64-w64-mingw32-gcc -O1 -mwindows -static -o denormprobe.exe denormprobe.c
#include <windows.h>
#include <stdio.h>
#include <string.h>
#include <xmmintrin.h>
#include <math.h>
static FILE *out;
static volatile float eps = 1.401298e-45f, eight = 8.0f, zero = 0.0f;
static unsigned f2u(float f) { unsigned u; memcpy(&u, &f, 4); return u; }
static int approximately(float a, float b) {   // UnityEngine.Mathf.Approximately
    float d = fabsf(b - a), m = fabsf(a) > fabsf(b) ? fabsf(a) : fabsf(b), t = 1e-6f * m, e8 = eps * eight;
    return d < (t > e8 ? t : e8);
}
static void report(const char *when) {
    float e8 = eps * eight;
    fprintf(out, "%-34s mxcsr %08x  eps bits %08x  eps*8 bits %08x (want 00000008)  eps==0 %d  0<eps*8 %d  Approximately(0,0) %d (want 1)\n",
            when, _mm_getcsr(), f2u(eps), f2u(e8), eps == 0.0f, zero < e8, approximately(zero, zero));
    fflush(out);
}
int WINAPI WinMain(HINSTANCE inst, HINSTANCE prev, LPSTR cmd, int show) {
    out = fopen("C:\\denormprobe.txt", "w");
    report("at start");
    for (int i = 0; i < 3; i++) report("again (translated code cached)");
    OutputDebugStringA("denormprobe: an exception through the engine");
    report("after OutputDebugString");
    unsigned mx = _mm_getcsr();
    _mm_setcsr(mx & ~0x8040u); report("MXCSR written, FTZ+DAZ off");
    _mm_setcsr(mx | 0x8040u); report("MXCSR written, FTZ+DAZ on");
    _mm_setcsr(mx); report("MXCSR written back");
    fprintf(out, "denormprobe ended\n"); fclose(out);
    return 0;
}
