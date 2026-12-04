// x86 float instructions as FEX translates them, against the answers real x86 gives. Writes C:\fpprobe.txt: one line
// per test, "ok" or "BAD got ... want ...". Aimed at Unity's BaseInputModule.DetermineMoveDirection, which returns Down
// when its first test (x*x + y*y < deadZone*deadZone) is wrongly false or NaN gets in (IL2CPP games' menus run down).
// Build: x86_64-w64-mingw32-gcc -O2 -msse4.1 -mwindows -static -o fpprobe.exe fpprobe.c
#include <windows.h>
#include <stdio.h>
#include <math.h>
#include <string.h>
#include <smmintrin.h>
static FILE *out; static int bad;
static void check(const char *name, unsigned long long got, unsigned long long want) {
    if (got != want) bad++;
    fprintf(out, "%-34s %s got %llx want %llx\n", name, got == want ? "ok " : "BAD", got, want); fflush(out);
}
static unsigned f2u(float f) { unsigned u; memcpy(&u, &f, 4); return u; }
static unsigned long long d2u(double d) { unsigned long long u; memcpy(&u, &d, 8); return u; }
// eflags after comiss/ucomiss a,b (ZF PF CF in bits 6,2,0)
#define FLAGS(op, a, b) ({ unsigned long long fl; __asm__ volatile(op " %2, %1\n\tpushfq\n\tpopq %0" : "=r"(fl) : "x"(a), "x"(b) : "cc"); fl & 0x45; })
#define SETCC(op, cc, a, b) ({ unsigned char r; __asm__ volatile(op " %2, %1\n\tset" cc " %0" : "=r"(r) : "x"(a), "x"(b) : "cc"); r; })
static volatile float vz = 0.0f, vdz = 0.6f, vnan, vneg0 = -0.0f, vone = 1.0f, vhalf = 0.5f;
static volatile double dz = 0.0, ddz = 0.6;
static int moveDir(float x, float y, float deadZone) {   // Unity's BaseInputModule.DetermineMoveDirection
    if (x * x + y * y < deadZone * deadZone) return 4;   // None
    if (fabsf(x) > fabsf(y)) return x > 0 ? 2 : 0;        // Right : Left
    return y > 0 ? 1 : 3;                                // Up : Down
}
int WINAPI WinMain(HINSTANCE inst, HINSTANCE prev, LPSTR cmd, int show) {
    out = fopen("C:\\fpprobe.txt", "w");
    vnan = nanf("");
    float z = vz, d = vdz, n = vnan, m0 = vneg0, one = vone;
    float sq = z * z + z * z, dd = d * d;
    // comiss b, a sets flags from a ? b: unordered ZF PF CF = 1 1 1; a > b: 000; a < b: CF; equal: ZF
    check("comiss 0 vs 0.36 (less: CF)", FLAGS("comiss", sq, dd), 0x01);
    check("comiss 0.36 vs 0 (greater)", FLAGS("comiss", dd, sq), 0x00);
    check("comiss 0 vs 0 (equal: ZF)", FLAGS("comiss", z, z), 0x40);
    check("comiss -0 vs 0 (equal: ZF)", FLAGS("comiss", m0, z), 0x40);
    check("comiss NaN vs 0 (unordered)", FLAGS("comiss", n, z), 0x45);
    check("ucomiss 0 vs 0.36 (less: CF)", FLAGS("ucomiss", sq, dd), 0x01);
    check("ucomiss NaN vs 1 (unordered)", FLAGS("ucomiss", n, one), 0x45);
    check("setb  after comiss 0<0.36", SETCC("comiss", "b", sq, dd), 1);
    check("seta  after comiss 0.36>0", SETCC("comiss", "a", dd, sq), 1);
    check("setae after comiss 0>=0.36", SETCC("comiss", "ae", sq, dd), 0);
    check("setbe after comiss 0<=0.36", SETCC("comiss", "be", sq, dd), 1);
    check("setp  after ucomiss NaN", SETCC("ucomiss", "p", n, one), 1);
    check("setnp after ucomiss 0,0.36", SETCC("ucomiss", "np", sq, dd), 1);
    { double a = dz, b = ddz * ddz;
      check("comisd 0 vs 0.36 (less: CF)", FLAGS("comisd", a, b), 0x01); }
    // packed/scalar compares produce masks
    { __m128 a = _mm_set_ss(sq), b = _mm_set_ss(dd);
      check("cmpltss 0 < 0.36", (unsigned)_mm_cvtsi128_si32(_mm_castps_si128(_mm_cmplt_ss(a, b))), 0xffffffff);
      check("cmpless 0.36 <= 0", (unsigned)_mm_cvtsi128_si32(_mm_castps_si128(_mm_cmple_ss(b, a))), 0);
      check("cmpunordss NaN", (unsigned)_mm_cvtsi128_si32(_mm_castps_si128(_mm_cmpunord_ss(_mm_set_ss(n), a))), 0xffffffff);
      check("cmpltps 0 < 0.36", (unsigned)_mm_movemask_ps(_mm_cmplt_ps(_mm_set1_ps(sq), _mm_set1_ps(dd))), 0xf);
      check("comiss intrinsic lt", _mm_comilt_ss(a, b), 1);
      check("ucomiss intrinsic lt", _mm_ucomilt_ss(a, b), 1);
      check("comiss intrinsic gt", _mm_comigt_ss(a, b), 0); }
    // min/max NaN ordering (x86 returns the second operand when either is NaN)
    check("minss(NaN, 1) = 1", f2u(_mm_cvtss_f32(_mm_min_ss(_mm_set_ss(n), _mm_set_ss(one)))), f2u(1.0f));
    check("minss(1, NaN) = NaN", f2u(_mm_cvtss_f32(_mm_min_ss(_mm_set_ss(one), _mm_set_ss(n)))) >> 22 & 0x1ff, 0x1ff);
    check("maxss(-0, 0) = 0", f2u(_mm_cvtss_f32(_mm_max_ss(_mm_set_ss(m0), _mm_set_ss(z)))), 0);
    check("maxss(0, -0) = -0", f2u(_mm_cvtss_f32(_mm_max_ss(_mm_set_ss(z), _mm_set_ss(m0)))), 0x80000000);
    // arithmetic edge cases
    check("sqrtss(0) = 0", f2u(_mm_cvtss_f32(_mm_sqrt_ss(_mm_set_ss(z)))), 0);
    check("rsqrtss(0) = +inf", f2u(_mm_cvtss_f32(_mm_rsqrt_ss(_mm_set_ss(z)))), 0x7f800000);
    check("rcpss(0) = +inf", f2u(_mm_cvtss_f32(_mm_rcp_ss(_mm_set_ss(z)))), 0x7f800000);
    check("0/0 sign (x86: -NaN)", f2u(z / z) >> 31, 1);
    check("cvttss2si NaN = 0x80000000", (unsigned)_mm_cvttss_si32(_mm_set_ss(n)), 0x80000000);
    check("cvttss2si 1e10 = 0x80000000", (unsigned)_mm_cvttss_si32(_mm_set_ss(1e10f)), 0x80000000);
    check("cvtss2si 0.5 = 0 (even)", (unsigned)_mm_cvtss_si32(_mm_set_ss(vhalf)), 0);
    check("andps abs(-0) = 0", f2u(fabsf(m0)), 0);
    check("dpps (0,0)·(0,0)", f2u(_mm_cvtss_f32(_mm_dp_ps(_mm_setzero_ps(), _mm_setzero_ps(), 0x31))), 0);
    check("roundss 0.5 nearest = 0", f2u(_mm_cvtss_f32(_mm_round_ss(_mm_setzero_ps(), _mm_set_ss(vhalf), 0))), 0);
    check("roundss -0.5 floor = -1", f2u(_mm_cvtss_f32(_mm_round_ss(_mm_setzero_ps(), _mm_set_ss(-vhalf), 1))), f2u(-1.0f));
    // MXCSR: denormals, rounding mode, exception masks as a game leaves them
    { unsigned mx = _mm_getcsr(); fprintf(out, "mxcsr %08x\n", mx);
      _mm_setcsr(mx | 0x8040);   // FTZ + DAZ, as Unity's player sets
      volatile float tiny = 1e-40f;
      check("DAZ: tiny*1 = 0", f2u(tiny * vone), 0);
      check("DAZ: tiny < 0.36", tiny * tiny < dd, 1);
      check("FTZ: moveDir under DAZ = None", moveDir(vz, vz, vdz), 4);
      _mm_setcsr(mx); }
    // the function itself, many times (a translated block, then its cached copy)
    int dirs[5] = {0};
    for (int i = 0; i < 100000; i++) dirs[moveDir(vz, vz, vdz)]++;
    check("moveDir(0,0,0.6) = None x100000", dirs[4], 100000);
    check("moveDir(0,-1,0.6) = Down", moveDir(vz, -vone, vdz), 3);
    check("moveDir(1,0,0.6) = Right", moveDir(vone, vz, vdz), 2);
    fprintf(out, "fpprobe ended: %d bad\n", bad);
    fclose(out);
    return 0;
}
