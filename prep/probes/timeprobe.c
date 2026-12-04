// Windows' clocks as games read them for frame time: QueryPerformanceFrequency, QueryPerformanceCounter on 4 threads at
// once (a later read on any thread must never be smaller than an earlier read on another), GetTickCount64 and
// timeGetTime. Writes C:\timeprobe.txt. Build: x86_64-w64-mingw32-gcc -O2 -mwindows -static -o timeprobe.exe timeprobe.c -lwinmm
#include <windows.h>
#include <stdio.h>
static FILE *out; static volatile LONG64 gMax; static volatile LONG gBackLocal[4], gBackGlobal[4]; static volatile LONG64 gWorst[4];
static volatile LONG gStop;
static DWORD WINAPI worker(void *p) {
    int t = (int)(INT_PTR)p; LARGE_INTEGER prev = {0}, now;
    while (!gStop) {
        QueryPerformanceCounter(&now);
        if (prev.QuadPart && now.QuadPart < prev.QuadPart) { gBackLocal[t]++; if (prev.QuadPart - now.QuadPart > gWorst[t]) gWorst[t] = prev.QuadPart - now.QuadPart; }
        LONG64 m = gMax;
        if (now.QuadPart < m) { gBackGlobal[t]++; if (m - now.QuadPart > gWorst[t]) gWorst[t] = m - now.QuadPart; }
        while (now.QuadPart > m && InterlockedCompareExchange64(&gMax, now.QuadPart, m) != m) m = gMax;
        prev = now;
    }
    return 0;
}
int WINAPI WinMain(HINSTANCE inst, HINSTANCE prev, LPSTR cmd, int show) {
    out = fopen("C:\\timeprobe.txt", "w");
    LARGE_INTEGER f, a, b; BOOL ok = QueryPerformanceFrequency(&f);
    fprintf(out, "QueryPerformanceFrequency: ok %d, %lld per second\n", ok, f.QuadPart);
    QueryPerformanceCounter(&a); ULONGLONG t0 = GetTickCount64(); DWORD m0 = timeGetTime();
    Sleep(1000);
    QueryPerformanceCounter(&b); ULONGLONG t1 = GetTickCount64(); DWORD m1 = timeGetTime();
    fprintf(out, "over a 1 s Sleep: QPC %.6f s, GetTickCount64 %llu ms, timeGetTime %lu ms\n",
            f.QuadPart ? (double)(b.QuadPart - a.QuadPart) / f.QuadPart : -1.0, t1 - t0, m1 - m0);
    // a tight loop on one thread: smallest and largest step, and any step backwards
    LONG64 minStep = -1, maxStep = 0, back = 0; LARGE_INTEGER p = a, n; DWORD end = GetTickCount() + 2000;
    QueryPerformanceCounter(&p);
    while (GetTickCount() < end) {
        QueryPerformanceCounter(&n); LONG64 s = n.QuadPart - p.QuadPart;
        if (s < 0) back++; else { if (s && (minStep < 0 || s < minStep)) minStep = s; if (s > maxStep) maxStep = s; }
        p = n;
    }
    fprintf(out, "one thread, 2 s: %lld steps back, smallest step %lld, largest %lld ticks\n", back, minStep, maxStep);
    HANDLE th[4]; for (int i = 0; i < 4; i++) th[i] = CreateThread(NULL, 0, worker, (void *)(INT_PTR)i, 0, NULL);
    Sleep(10000); gStop = 1; WaitForMultipleObjects(4, th, TRUE, 5000);
    for (int i = 0; i < 4; i++)
        fprintf(out, "thread %d, 10 s: %ld back on itself, %ld below another thread's earlier read, worst %lld ticks (%.3f ms)\n", i,
                gBackLocal[i], gBackGlobal[i], gWorst[i], f.QuadPart ? gWorst[i] * 1000.0 / f.QuadPart : -1.0);
    // Unity's own deltaTime source: frame-to-frame QPC as a float, as many times as a minute of frames
    float worstDt = 0, minDt = 1e9f; int negDt = 0, zeroDt = 0;
    QueryPerformanceCounter(&p);
    for (int i = 0; i < 3600; i++) {
        Sleep(16); QueryPerformanceCounter(&n);
        float dt = (float)(n.QuadPart - p.QuadPart) / (float)f.QuadPart; p = n;
        if (dt < 0) negDt++; if (dt == 0) zeroDt++; if (dt > worstDt) worstDt = dt; if (dt < minDt) minDt = dt;
    }
    fprintf(out, "3600 frames of Sleep(16): %d negative, %d zero, smallest %.6f s, largest %.6f s\n", negDt, zeroDt, minDt, worstDt);
    fprintf(out, "timeprobe ended\n");
    fclose(out);
    return 0;
}
