// The C runtime's float maths as IL2CPP games call it (ucrtbase.dll and msvcrt.dll, Wine's builds here), on the edge
// cases input smoothing and physics hit: zero, negative zero, tiny, huge, infinities. Writes C:\mathprobe.txt, one line
// per call: "ok" or "BAD got ... want ...". Build: x86_64-w64-mingw32-gcc -O1 -mwindows -static -o mathprobe.exe mathprobe.c
#include <windows.h>
#include <stdio.h>
#include <string.h>
#include <xmmintrin.h>
static FILE *out; static int bad;
typedef float (*F1)(float); typedef float (*F2)(float, float);
typedef double (*D1)(double); typedef double (*D2)(double, double);
static unsigned f2u(float f) { unsigned u; memcpy(&u, &f, 4); return u; }
static unsigned long long d2u(double d) { unsigned long long u; memcpy(&u, &d, 8); return u; }
static float u2f(unsigned u) { float f; memcpy(&f, &u, 4); return f; }
static int same(unsigned a, unsigned b) { return a == b || ((a & 0x7fffffff) > 0x7f800000 && (b & 0x7fffffff) > 0x7f800000); }   // any NaN matches NaN
static void cf(const char *dll, const char *fn, unsigned got, unsigned want, const char *args) {
    int okk = same(got, want); if (!okk) bad++;
    fprintf(out, "%-12s %-6s(%-14s) %s got %08x want %08x\n", dll, fn, args, okk ? "ok " : "BAD", got, want); fflush(out);
}
static void cd(const char *dll, const char *fn, unsigned long long got, unsigned long long want, const char *args) {
    int okk = got == want || ((got & ~(1ULL << 63)) > 0x7ff0000000000000ULL && (want & ~(1ULL << 63)) > 0x7ff0000000000000ULL);
    if (!okk) bad++;
    fprintf(out, "%-12s %-6s(%-14s) %s got %016llx want %016llx\n", dll, fn, args, okk ? "ok " : "BAD", got, want); fflush(out);
}
#define NANF 0x7fc00000u
#define INF 0x7f800000u
#define NINF 0xff800000u
#define ONE 0x3f800000u
#define NZ 0x80000000u
int WINAPI WinMain(HINSTANCE inst, HINSTANCE prev, LPSTR cmd, int show) {
    out = fopen("C:\\mathprobe.txt", "w");
    const char *dlls[2] = {"ucrtbase.dll", "msvcrt.dll"};
    for (int d = 0; d < 2; d++) {
        HMODULE m = LoadLibraryA(dlls[d]);
        fprintf(out, "%s: %p\n", dlls[d], m);
        if (!m) continue;
        F2 powf_ = (F2)GetProcAddress(m, "powf"); F1 expf_ = (F1)GetProcAddress(m, "expf"), logf_ = (F1)GetProcAddress(m, "logf"),
            sqrtf_ = (F1)GetProcAddress(m, "sqrtf"), floorf_ = (F1)GetProcAddress(m, "floorf"), sinf_ = (F1)GetProcAddress(m, "sinf"),
            cosf_ = (F1)GetProcAddress(m, "cosf"), log10f_ = (F1)GetProcAddress(m, "log10f"), ceilf_ = (F1)GetProcAddress(m, "ceilf");
        F2 atan2f_ = (F2)GetProcAddress(m, "atan2f"), fmodf_ = (F2)GetProcAddress(m, "fmodf");
        D2 pow_ = (D2)GetProcAddress(m, "pow"); D1 exp_ = (D1)GetProcAddress(m, "exp");
        const char *n = dlls[d];
        if (powf_) {
            cf(n, "powf", f2u(powf_(0, 2)), 0, "0, 2");
            cf(n, "powf", f2u(powf_(0, 0.5f)), 0, "0, 0.5");
            cf(n, "powf", f2u(powf_(u2f(NZ), 3)), NZ, "-0, 3");
            cf(n, "powf", f2u(powf_(u2f(NZ), 2)), 0, "-0, 2");
            cf(n, "powf", f2u(powf_(0, 0)), ONE, "0, 0");
            cf(n, "powf", f2u(powf_(0.5f, 0)), ONE, "0.5, 0");
            cf(n, "powf", f2u(powf_(0, -1)), INF, "0, -1");
            cf(n, "powf", f2u(powf_(1e-20f, 3)), 0, "1e-20, 3");
            cf(n, "powf", f2u(powf_(0.9f, 1000)), 0x00000000u, "0.9, 1000");
            cf(n, "powf", f2u(powf_(2, -150)), 0, "2, -150");
            cf(n, "powf", f2u(powf_(-0.5f, 2)), 0x3e800000u, "-0.5, 2");
            cf(n, "powf", f2u(powf_(-0.5f, 0.5f)), NANF, "-0.5, 0.5");
            cf(n, "powf", f2u(powf_(1, u2f(NANF))), ONE, "1, NaN");
            cf(n, "powf", f2u(powf_(0.5f, u2f(INF))), 0, "0.5, inf");
            cf(n, "powf", f2u(powf_(2, 0.5f)), 0x3fb504f3u, "2, 0.5");
        }
        if (expf_) { cf(n, "expf", f2u(expf_(u2f(NINF))), 0, "-inf"); cf(n, "expf", f2u(expf_(-200)), 0, "-200");
                     cf(n, "expf", f2u(expf_(0)), ONE, "0"); cf(n, "expf", f2u(expf_(-0.1f)), 0x3f67a36du, "-0.1"); }
        if (logf_) { cf(n, "logf", f2u(logf_(0)), NINF, "0"); cf(n, "logf", f2u(logf_(1)), 0, "1"); cf(n, "logf", f2u(logf_(-1)), NANF, "-1"); }
        if (log10f_) cf(n, "log10f", f2u(log10f_(0)), NINF, "0");
        if (sqrtf_) { cf(n, "sqrtf", f2u(sqrtf_(0)), 0, "0"); cf(n, "sqrtf", f2u(sqrtf_(u2f(NZ))), NZ, "-0"); cf(n, "sqrtf", f2u(sqrtf_(1e-40f)), 0x1e3ce4e7u, "1e-40"); }
        if (floorf_) { cf(n, "floorf", f2u(floorf_(u2f(NZ))), NZ, "-0"); cf(n, "floorf", f2u(floorf_(-0.5f)), 0xbf800000u, "-0.5"); }
        if (ceilf_) cf(n, "ceilf", f2u(ceilf_(-0.5f)), NZ, "-0.5");
        if (sinf_) { cf(n, "sinf", f2u(sinf_(0)), 0, "0"); cf(n, "sinf", f2u(sinf_(u2f(NZ))), NZ, "-0"); }
        if (cosf_) cf(n, "cosf", f2u(cosf_(0)), ONE, "0");
        if (atan2f_) { cf(n, "atan2f", f2u(atan2f_(0, 0)), 0, "0, 0"); cf(n, "atan2f", f2u(atan2f_(u2f(NZ), 1)), NZ, "-0, 1"); }
        if (fmodf_) { cf(n, "fmodf", f2u(fmodf_(0, 1)), 0, "0, 1"); cf(n, "fmodf", f2u(fmodf_(1, 0)), NANF, "1, 0"); }
        if (pow_) { cd(n, "pow", d2u(pow_(0, 2)), 0, "0, 2"); cd(n, "pow", d2u(pow_(0, 0.5)), 0, "0, 0.5"); cd(n, "pow", d2u(pow_(0.9, 1000)), 0, "0.9, 1000"); }
        if (exp_) cd(n, "exp", d2u(exp_(-1000)), 0, "-1000");
        // and the floating-point state after all of that, as the game would find it
        fprintf(out, "%s: mxcsr after %08x\n", n, _mm_getcsr());
    }
    fprintf(out, "mathprobe ended: %d bad\n", bad);
    fclose(out);
    return 0;
}
