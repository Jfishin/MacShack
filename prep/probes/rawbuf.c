// The keyboard as Unity's Input System reads it on Windows: raw input registered for the process (no target window),
// read each frame in batches with GetRawInputBuffer before the message loop runs. Writes C:\rawbuf.txt: every keyboard
// record (key, make code, flags, down/up), a count of mouse records, and how many records each batch held.
// Build: x86_64-w64-mingw32-gcc -O2 -mwindows -static -o rawbuf.exe rawbuf.c
#include <windows.h>
typedef unsigned long long QWORD;
#include <stdio.h>
static FILE *out; static DWORD t0;
static void say(const char *f, ...) {
    va_list a; va_start(a, f); fprintf(out, "%6.2f ", (GetTickCount() - t0) / 1000.0); vfprintf(out, f, a); fputc('\n', out); fflush(out); va_end(a);
}
static unsigned wmInput;
static LRESULT CALLBACK wnd(HWND h, UINT m, WPARAM w, LPARAM l) {
    if (m == WM_INPUT) {   // the event itself, read as Unity's handler reads it first
        wmInput++;
        RAWINPUT r; UINT n = sizeof r;
        UINT got = GetRawInputData((HRAWINPUT)l, RID_INPUT, &r, &n, sizeof(RAWINPUTHEADER));
        if (got == (UINT)-1) say("WM_INPUT %u (wParam %u): GetRawInputData failed %lu", wmInput, (unsigned)w, GetLastError());
        else if (r.header.dwType == RIM_TYPEKEYBOARD)
            say("WM_INPUT %u (wParam %u) %s vk %02X make %02X flags %X message %04X time %lu", wmInput, (unsigned)w,
                r.data.keyboard.Flags & RI_KEY_BREAK ? "up  " : "down", r.data.keyboard.VKey, r.data.keyboard.MakeCode,
                r.data.keyboard.Flags, r.data.keyboard.Message, (unsigned long)GetMessageTime());
        else if (r.header.dwType != RIM_TYPEMOUSE) say("WM_INPUT %u type %lu", wmInput, r.header.dwType);
    }
    if (m == WM_KEYDOWN || m == WM_KEYUP) say("msg %s vk %02X time %lu", m == WM_KEYDOWN ? "down" : "up  ", (int)w, (unsigned long)GetMessageTime());
    if (m == WM_DESTROY) { PostQuitMessage(0); return 0; }
    return DefWindowProcA(h, m, w, l);
}
int WINAPI WinMain(HINSTANCE inst, HINSTANCE prev, LPSTR cmd, int show) {
    out = fopen("C:\\rawbuf.txt", "w"); t0 = GetTickCount();
    WNDCLASSA c = {0}; c.lpfnWndProc = wnd; c.hInstance = inst; c.lpszClassName = "rawbuf"; c.hbrBackground = (HBRUSH)GetStockObject(DKGRAY_BRUSH);
    RegisterClassA(&c);
    // As Unity does: created hidden, shown without activation, then focused.
    HWND h = CreateWindowA("rawbuf", "rawbuf: press keys", WS_OVERLAPPEDWINDOW, 0, 0, 800, 600, 0, 0, inst, 0);
    RAWINPUTDEVICE rid[2] = {{1, 6, 0, NULL}, {1, 2, 0, NULL}};   // keyboard, mouse; no target window
    say("registered (no target): %d err %lu", RegisterRawInputDevices(rid, 2, sizeof *rid), GetLastError());
    SetWindowPos(h, HWND_TOP, 0, 0, 800, 600, SWP_SHOWWINDOW | SWP_NOACTIVATE);
    SetFocus(h);
    say("foreground %p focus %p window %p", GetForegroundWindow(), GetFocus(), h);
    unsigned mice = 0, batches = 0, records = 0; DWORD lastNote = 0;
    BYTE buf[16384] __attribute__((aligned(16)));
    while (GetTickCount() - t0 < 45000) {
        for (;;) {   // drain the raw input buffer, as Unity's player loop does each frame
            UINT size = sizeof buf;
            UINT n = GetRawInputBuffer((RAWINPUT *)buf, &size, sizeof(RAWINPUTHEADER));
            if (n == (UINT)-1) { say("GetRawInputBuffer failed: %lu", GetLastError()); break; }
            if (!n) break;
            batches++; records += n;
            RAWINPUT *r = (RAWINPUT *)buf;
            for (UINT i = 0; i < n; i++) {
                if (r->header.dwType == RIM_TYPEKEYBOARD)
                    say("buf  %s vk %02X make %02X flags %X msg %04X (batch of %u, record size %lu)", r->data.keyboard.Flags & RI_KEY_BREAK ? "up  " : "down",
                        r->data.keyboard.VKey, r->data.keyboard.MakeCode, r->data.keyboard.Flags, r->data.keyboard.Message, n, r->header.dwSize);
                else if (r->header.dwType == RIM_TYPEMOUSE) mice++;
                else say("buf  type %lu size %lu", r->header.dwType, r->header.dwSize);
                r = NEXTRAWINPUTBLOCK(r);
            }
        }
        MSG msg;
        while (PeekMessageA(&msg, 0, 0, 0, PM_REMOVE)) { TranslateMessage(&msg); DispatchMessageA(&msg); }
        if (GetTickCount() - lastNote > 5000) {
            lastNote = GetTickCount();
            say("so far: %u batches, %u records, %u mouse, %u WM_INPUT; foreground %p focus %p", batches, records, mice, wmInput, GetForegroundWindow(), GetFocus());
        }
        Sleep(16);
    }
    say("rawbuf ended");
    fclose(out);
    return 0;
}
