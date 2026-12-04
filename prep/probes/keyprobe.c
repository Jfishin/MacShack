// Every way a Windows game can read the keyboard, in one program: key messages, the raw keyboard stream (WM_INPUT),
// GetAsyncKeyState, GetKeyboardState and DirectInput 8. Writes C:\keyprobe.txt: each key going down and up on each
// path, and every 0.5 s any key a path still holds. Run it in MacShack Play (--play-run <path>), press a few keys,
// let go, wait; it ends after 75 s. Build: x86_64-w64-mingw32-gcc -O2 -mwindows -o keyprobe.exe keyprobe.c -ldinput8 -ldxguid -ladvapi32 -lsetupapi -lhid
#define DIRECTINPUT_VERSION 0x0800
#include <windows.h>
#include <dinput.h>
#include <stdio.h>
#include <setupapi.h>
#include <hidsdi.h>
#include <hidpi.h>
static FILE *out;
static DWORD t0;
static void say(const char *f, ...) {
    va_list a; va_start(a, f); fprintf(out, "%6.2f ", (GetTickCount() - t0) / 1000.0); vfprintf(out, f, a); fputc('\n', out); fflush(out); va_end(a);
}
static LRESULT CALLBACK wnd(HWND h, UINT m, WPARAM w, LPARAM l) {
    switch (m) {
    case WM_KEYDOWN: case WM_SYSKEYDOWN: say("msg  down vk %02X scan %02X ext %d repeat %d", (int)w, (int)(l >> 16) & 0xff, (int)(l >> 24) & 1, (int)(l >> 30) & 1); return 0;
    case WM_KEYUP: case WM_SYSKEYUP: say("msg  up   vk %02X scan %02X ext %d", (int)w, (int)(l >> 16) & 0xff, (int)(l >> 24) & 1); return 0;
    case WM_INPUT: {
        RAWINPUT r; UINT n = sizeof r;
        UINT got = GetRawInputData((HRAWINPUT)l, RID_INPUT, &r, &n, sizeof(RAWINPUTHEADER));
        static unsigned mice;
        if (got == (UINT)-1) say("raw  WM_INPUT, GetRawInputData failed: %lu", GetLastError());
        else if (r.header.dwType == RIM_TYPEKEYBOARD)
            say("raw  %s vk %02X make %02X flags %X message %04X extra %lX device %p", r.data.keyboard.Flags & RI_KEY_BREAK ? "up  " : "down",
                r.data.keyboard.VKey, r.data.keyboard.MakeCode, r.data.keyboard.Flags, r.data.keyboard.Message,
                r.data.keyboard.ExtraInformation, r.header.hDevice);
        else if (r.header.dwType != RIM_TYPEMOUSE || ++mice % 50 == 1) say("raw  type %lu device %p (mouse reports so far %u)", r.header.dwType, r.header.hDevice, mice);
        break;
    }
    case WM_PAINT: {
        PAINTSTRUCT ps; HDC dc = BeginPaint(h, &ps); RECT rc; GetClientRect(h, &rc);
        HFONT f = CreateFontA(72, 0, 0, 0, FW_BOLD, 0, 0, 0, 0, 0, 0, 0, 0, "Arial"); SelectObject(dc, f);
        SetBkMode(dc, TRANSPARENT); SetTextColor(dc, RGB(255, 255, 255));
        DrawTextA(dc, "PRESS KEYS NOW: Esc, S, Down", -1, &rc, DT_CENTER | DT_VCENTER | DT_SINGLELINE);
        DeleteObject(f); EndPaint(h, &ps); return 0;
    }
    case WM_DESTROY: PostQuitMessage(0); return 0;
    }
    return DefWindowProcA(h, m, w, l);
}
static BOOL CALLBACK enumDev(LPCDIDEVICEINSTANCEA d, LPVOID ctx) {
    say("dinput device type %08lX \"%s\" \"%s\"", d->dwDevType, d->tszInstanceName, d->tszProductName);
    return DIENUM_CONTINUE;
}
static void listDevices(void) {
    UINT nd = 0; GetRawInputDeviceList(NULL, &nd, sizeof(RAWINPUTDEVICELIST));
    say("raw devices: %u", nd);
    RAWINPUTDEVICELIST list[32]; if (nd > 32) nd = 32; nd = GetRawInputDeviceList(list, &nd, sizeof *list);
    for (UINT i = 0; i < nd && nd != (UINT)-1; i++) {
        char name[256] = ""; UINT len = sizeof name; GetRawInputDeviceInfoA(list[i].hDevice, RIDI_DEVICENAME, name, &len);
        say("raw device %p type %lu %s", list[i].hDevice, list[i].dwType, name);
    }
}
// Every HID device interface, as Unity's Input System can open them: name, ids, usage, and the first reports.
static void listHid(void) {
    GUID hid; HidD_GetHidGuid(&hid);
    HDEVINFO set = SetupDiGetClassDevsA(&hid, NULL, NULL, DIGCF_PRESENT | DIGCF_DEVICEINTERFACE);
    say("hid: SetupDiGetClassDevs %s", set == INVALID_HANDLE_VALUE ? "failed" : "ok");
    if (set == INVALID_HANDLE_VALUE) return;
    SP_DEVICE_INTERFACE_DATA ifd = {sizeof ifd};
    int n = 0;
    for (DWORD i = 0; SetupDiEnumDeviceInterfaces(set, NULL, &hid, i, &ifd); i++, n++) {
        char buf[1024]; SP_DEVICE_INTERFACE_DETAIL_DATA_A *det = (void *)buf; det->cbSize = sizeof *det;
        if (!SetupDiGetDeviceInterfaceDetailA(set, &ifd, det, sizeof buf, NULL, NULL)) { say("hid %lu: no detail", i); continue; }
        HANDLE h = CreateFileA(det->DevicePath, GENERIC_READ | GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_WRITE, NULL, OPEN_EXISTING, 0, NULL);
        if (h == INVALID_HANDLE_VALUE) h = CreateFileA(det->DevicePath, 0, FILE_SHARE_READ | FILE_SHARE_WRITE, NULL, OPEN_EXISTING, 0, NULL);
        HIDD_ATTRIBUTES a = {sizeof a}; wchar_t prod[128] = L"";
        PHIDP_PREPARSED_DATA pp = NULL; HIDP_CAPS caps = {0};
        if (h != INVALID_HANDLE_VALUE) {
            HidD_GetAttributes(h, &a); HidD_GetProductString(h, prod, sizeof prod);
            if (HidD_GetPreparsedData(h, &pp)) HidP_GetCaps(pp, &caps);
        }
        say("hid %lu: %s open %d vid %04X pid %04X \"%ls\" usage %X:%X input report %u bytes", i, det->DevicePath,
            h != INVALID_HANDLE_VALUE, a.VendorID, a.ProductID, prod, caps.UsagePage, caps.Usage, caps.InputReportByteLength);
        if (h != INVALID_HANDLE_VALUE && caps.InputReportByteLength && caps.InputReportByteLength < 256) {   // its state now
            BYTE r[256] = {0};
            if (HidD_GetInputReport(h, r, caps.InputReportByteLength)) {
                char hex[800]; int k = 0;
                for (int b = 0; b < caps.InputReportByteLength && k < 760; b++) k += sprintf(hex + k, "%02X ", r[b]);
                say("hid %lu: report %s", i, hex);
            } else say("hid %lu: no input report (%lu)", i, GetLastError());
        }
        if (pp) HidD_FreePreparsedData(pp);
        if (h != INVALID_HANDLE_VALUE) CloseHandle(h);
    }
    say("hid: %d interfaces", n);
    SetupDiDestroyDeviceInfoList(set);
}
int WINAPI WinMain(HINSTANCE inst, HINSTANCE prev, LPSTR cmd, int show) {
    out = fopen("C:\\keyprobe.txt", "w"); t0 = GetTickCount();
    WNDCLASSA c = {0}; c.lpfnWndProc = wnd; c.hInstance = inst; c.lpszClassName = "keyprobe"; c.hbrBackground = CreateSolidBrush(RGB(0, 200, 60));
    RegisterClassA(&c);
    HWND h = CreateWindowA("keyprobe", "keyprobe: press keys", WS_POPUP | WS_VISIBLE, 0, 0, GetSystemMetrics(SM_CXSCREEN), GetSystemMetrics(SM_CYSCREEN), 0, 0, inst, 0);
    SetForegroundWindow(h); SetFocus(h);
    RAWINPUTDEVICE rid[2] = {{1, 6, 0, NULL}, {1, 2, 0, NULL}};   // generic desktop: keyboard, mouse
    say("raw input registered: %d", RegisterRawInputDevices(rid, 2, sizeof *rid));
    listDevices();
    listHid();
    LPDIRECTINPUT8A di = NULL; LPDIRECTINPUTDEVICE8A kb = NULL;
    HRESULT hr = DirectInput8Create(inst, DIRECTINPUT_VERSION, &IID_IDirectInput8A, (void **)&di, NULL);
    if (SUCCEEDED(hr)) hr = IDirectInput8_CreateDevice(di, &GUID_SysKeyboard, &kb, NULL);
    if (SUCCEEDED(hr)) hr = IDirectInputDevice8_SetDataFormat(kb, &c_dfDIKeyboard);
    if (SUCCEEDED(hr)) hr = IDirectInputDevice8_SetCooperativeLevel(kb, h, DISCL_NONEXCLUSIVE | DISCL_BACKGROUND);
    if (SUCCEEDED(hr)) hr = IDirectInputDevice8_Acquire(kb);
    say("directinput keyboard: %08lX", (unsigned long)hr);
    if (di) IDirectInput8_EnumDevices(di, DI8DEVCLASS_ALL, enumDev, NULL, DIEDFL_ATTACHEDONLY);
    BYTE was[3][256] = {{0}};
    for (DWORD next = 0; GetTickCount() - t0 < 40000;) {
        MSG msg;
        while (PeekMessageA(&msg, 0, 0, 0, PM_REMOVE)) { TranslateMessage(&msg); DispatchMessageA(&msg); }
        BYTE now[3][256] = {{0}}, ks[256];
        for (int v = 1; v < 256; v++) now[0][v] = (GetAsyncKeyState(v) & 0x8000) != 0;
        if (GetKeyboardState(ks)) for (int v = 1; v < 256; v++) now[1][v] = (ks[v] & 0x80) != 0;
        BYTE dk[256] = {0};
        if (kb && SUCCEEDED(IDirectInputDevice8_GetDeviceState(kb, sizeof dk, dk))) for (int s = 0; s < 256; s++) now[2][s] = (dk[s] & 0x80) != 0;
        static const char *path[3] = {"async", "kbstate", "dinput"};
        for (int p = 0; p < 3; p++) for (int k = 1; k < 256; k++) if (now[p][k] != was[p][k])
            say("%-7s %s %s %02X", path[p], now[p][k] ? "down" : "up  ", p == 2 ? "scan" : "vk", k);
        static int services;
        if (!services && GetTickCount() - t0 > 999999) {   // the service manager, which starts services.exe (and plugplay)
            services = 1;
            SC_HANDLE m = OpenSCManagerA(NULL, NULL, SC_MANAGER_CONNECT);
            say("service manager: %p (error %lu)", m, m ? 0 : GetLastError());
            SC_HANDLE pnp = m ? OpenServiceA(m, "PlugPlay", SERVICE_START) : NULL;
            say("start PlugPlay: %d (error %lu)", pnp && StartServiceA(pnp, 0, NULL), GetLastError());
            Sleep(3000);
            listDevices();
            listHid();
            RegisterRawInputDevices(rid, 2, sizeof *rid);
            say("now press Esc, S, Down again");
        }
        if (GetTickCount() - t0 >= next) {   // what each path holds now
            next += 500;
            char line[1024]; int n = 0;
            for (int p = 0; p < 3; p++) for (int k = 1; k < 256; k++) if (now[p][k] && k != VK_LBUTTON && k != VK_RBUTTON && n < 900)
                n += sprintf(line + n, " %s:%02X", path[p], k);
            if (n) say("held%s", line);
        }
        memcpy(was, now, sizeof was);
        Sleep(10);
    }
    say("keyprobe ended");
    fclose(out);
    return 0;
}
