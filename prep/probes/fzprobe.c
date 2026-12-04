// What turns on denormal flushing behind MXCSR's back (the IL2CPP menu drift): Unity's Mathf.Approximately(0, 0) needs
// Mathf.Epsilon * 8 (1.4e-45 * 8) to stay 0x00000008. Each step is something a Unity player does all the time; after it,
// the thread it touched says whether it now flushes. Writes C:\fzprobe.txt.
// Build: x86_64-w64-mingw32-gcc -O1 -mwindows -static -o fzprobe.exe fzprobe.c
#include <windows.h>
#include <stdio.h>
#include <string.h>
#include <setjmp.h>
#include <xmmintrin.h>
static FILE *out;
static volatile float eps = 1.401298e-45f, eight = 8.0f;
static unsigned e8(void) { float f = eps * eight; unsigned u; memcpy(&u, &f, 4); return u; }
static void say(const char *when, unsigned bits, unsigned mx) {
    fprintf(out, "%-44s mxcsr %08x  eps*8 %08x %s\n", when, mx, bits, bits == 8 ? "ok" : "FLUSHING");
    fflush(out);
}
static void here(const char *when) { say(when, e8(), _mm_getcsr()); }

// A worker that keeps checking itself; the main thread suspends it the way IL2CPP's garbage collector stops the world.
static volatile LONG workerBad, workerRuns, workerStop;
static volatile unsigned workerMx;
static DWORD WINAPI worker(void *p) {
    while (!workerStop) {
        unsigned b = e8();
        if (b != 8) InterlockedExchange(&workerBad, 1);
        workerMx = _mm_getcsr();
        InterlockedIncrement(&workerRuns);
    }
    return 0;
}
static void workerSays(const char *when) {
    LONG n = workerRuns; while (workerRuns == n) Sleep(1);   // a fresh check after the step
    say(when, workerBad ? 0 : 8, workerMx);
    workerBad = 0;
}

static HANDLE mainThread;
static volatile LONG mainDone;
static DWORD WINAPI suspender(void *p) {   // suspends the main thread while it spins
    for (int i = 0; i < 200; i++) {
        SuspendThread(mainThread);
        CONTEXT c = {.ContextFlags = CONTEXT_FULL};
        GetThreadContext(mainThread, &c);
        if (i & 1) SetThreadContext(mainThread, &c);
        ResumeThread(mainThread);
        Sleep(1);
    }
    InterlockedExchange(&mainDone, 1);
    return 0;
}

static LONG CALLBACK veh(EXCEPTION_POINTERS *e) {
    if (e->ExceptionRecord->ExceptionCode == EXCEPTION_ACCESS_VIOLATION) { e->ContextRecord->Rip += 2; return EXCEPTION_CONTINUE_EXECUTION; }
    if (e->ExceptionRecord->ExceptionCode == 0xE0001234) return EXCEPTION_CONTINUE_EXECUTION;
    return EXCEPTION_CONTINUE_SEARCH;
}
static void CALLBACK apc(ULONG_PTR p) { here("  inside an APC"); }
static void CALLBACK fiberMain(void *back) { here("  inside a fiber"); SwitchToFiber(back); }
static jmp_buf jb;
static void deep(int n) { if (!n) longjmp(jb, 1); deep(n - 1); }
static int keys;
static LRESULT CALLBACK wndproc(HWND w, UINT m, WPARAM wp, LPARAM lp) {
    if (m == WM_KEYDOWN || m == WM_INPUT) { if (keys++ < 3) here(m == WM_KEYDOWN ? "  in the window procedure, WM_KEYDOWN" : "  in the window procedure, WM_INPUT"); }
    return DefWindowProcW(w, m, wp, lp);
}
static void pump(int ms) {
    DWORD end = GetTickCount() + ms; MSG msg;
    while (GetTickCount() < end) { while (PeekMessageW(&msg, 0, 0, 0, PM_REMOVE)) { TranslateMessage(&msg); DispatchMessageW(&msg); } Sleep(5); }
}
static void key(WORD vk) {
    INPUT in[2] = {{.type = INPUT_KEYBOARD, .ki.wVk = vk}, {.type = INPUT_KEYBOARD, .ki.wVk = vk, .ki.dwFlags = KEYEVENTF_KEYUP}};
    SendInput(2, in, sizeof *in);
}

int WINAPI WinMain(HINSTANCE inst, HINSTANCE prev, LPSTR cmd, int show) {
    out = fopen("C:\\fzprobe.txt", "w");
    here("at start");
    HANDLE t = CreateThread(0, 0, worker, 0, 0, 0);
    workerSays("worker, at start");
    for (int i = 0; i < 200; i++) { SuspendThread(t); CONTEXT c = {.ContextFlags = CONTEXT_FULL}; GetThreadContext(t, &c); ResumeThread(t); }
    workerSays("worker, after 200 suspend+GetThreadContext");
    for (int i = 0; i < 50; i++) { SuspendThread(t); CONTEXT c = {.ContextFlags = CONTEXT_FULL}; GetThreadContext(t, &c); SetThreadContext(t, &c); ResumeThread(t); }
    workerSays("worker, after 50 Get+SetThreadContext");
    for (int i = 0; i < 50; i++) { SuspendThread(t); CONTEXT c = {.ContextFlags = CONTEXT_ALL}; GetThreadContext(t, &c); SetThreadContext(t, &c); ResumeThread(t); }
    workerSays("worker, after 50 CONTEXT_ALL Get+Set");

    DuplicateHandle(GetCurrentProcess(), GetCurrentThread(), GetCurrentProcess(), &mainThread, 0, 0, DUPLICATE_SAME_ACCESS);
    CreateThread(0, 0, suspender, 0, 0, 0);
    while (!mainDone) { volatile unsigned b = e8(); (void)b; }
    here("main, after being suspended 200 times");

    AddVectoredExceptionHandler(1, veh);
    for (int i = 0; i < 20; i++) RaiseException(0xE0001234, 0, 0, 0);
    here("after 20 RaiseException, continued");
    for (int i = 0; i < 20; i++) { volatile int *z = 0; __asm__ volatile("movl (%%rax), %%eax" ::"a"(z)); }   // 2-byte load (8b 00)
    here("after 20 access violations, continued");
    for (int i = 0; i < 20; i++) if (!setjmp(jb)) deep(8);
    here("after 20 longjmp (unwinds)");
    CONTEXT c = {0}; volatile int once = 0; RtlCaptureContext(&c);
    if (!once) { once = 1; RtlRestoreContext(&c, 0); }
    here("after RtlCaptureContext+RtlRestoreContext");
    QueueUserAPC(apc, GetCurrentThread(), 0); SleepEx(10, TRUE);
    here("after an APC");
    void *me = ConvertThreadToFiber(0), *f = CreateFiber(0, fiberMain, me); SwitchToFiber(f);
    here("after a fiber switch");
    Sleep(50); SwitchToThread(); WaitForSingleObject(GetCurrentThread(), 20);
    here("after Sleep and waits");

    WNDCLASSW wc = {.lpfnWndProc = wndproc, .hInstance = inst, .lpszClassName = L"fz"};
    RegisterClassW(&wc);
    HWND w = CreateWindowW(L"fz", L"fzprobe", WS_OVERLAPPEDWINDOW | WS_VISIBLE, 0, 0, 640, 480, 0, 0, inst, 0);
    SetForegroundWindow(w); SetFocus(w);
    pump(300); here("after a window and its messages");
    RAWINPUTDEVICE rid = {1, 6, 0, w}; RegisterRawInputDevices(&rid, 1, sizeof rid);
    for (int i = 0; i < 6; i++) { key(i & 1 ? VK_DOWN : 'S'); pump(100); }
    here("after SendInput keys");
    pump(300);
    workerSays("worker, at the end");
    unsigned mx = _mm_getcsr();   // the engine's fix: a return from native code clears flushing MXCSR asked for
    _mm_setcsr(mx | 0x8040); here("MXCSR FTZ+DAZ on (flushes)");
    GetTickCount(); here("  then a call into native code (fix: ok)");
    _mm_setcsr(mx); here("MXCSR written back");
    workerStop = 1;
    fprintf(out, "keys seen by the window: %d\nfzprobe ended\n", keys); fclose(out);
    return 0;
}
