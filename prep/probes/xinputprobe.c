// XInput as Unity's Input System and Rewired poll it: every slot of xinput1_4 and xinput1_3, through XInputGetState,
// the hidden XInputGetStateEx (ordinal 100) and XInputGetCapabilities, every 100 ms for 30 s. Writes C:\xinputprobe.txt:
// each slot's answers at the start, and every change after (result, packet number, buttons, sticks, triggers).
// Build: x86_64-w64-mingw32-gcc -O2 -mwindows -static -o xinputprobe.exe xinputprobe.c
#include <windows.h>
#include <xinput.h>
#include <stdio.h>
#include <string.h>
static FILE *out; static DWORD t0;
static void say(const char *f, ...) {
    va_list a; va_start(a, f); fprintf(out, "%6.2f ", (GetTickCount() - t0) / 1000.0); vfprintf(out, f, a); fputc('\n', out); fflush(out); va_end(a);
}
typedef DWORD (WINAPI *GetState)(DWORD, XINPUT_STATE *);
typedef DWORD (WINAPI *GetCaps)(DWORD, DWORD, XINPUT_CAPABILITIES *);
int WINAPI WinMain(HINSTANCE inst, HINSTANCE prev, LPSTR cmd, int show) {
    out = fopen("C:\\xinputprobe.txt", "w"); t0 = GetTickCount();
    const char *dlls[2] = {"xinput1_4.dll", "xinput1_3.dll"};
    GetState state[2][2] = {{0}}; GetCaps caps[2] = {0};
    for (int d = 0; d < 2; d++) {
        HMODULE m = LoadLibraryA(dlls[d]);
        state[d][0] = m ? (GetState)GetProcAddress(m, "XInputGetState") : NULL;
        state[d][1] = m ? (GetState)GetProcAddress(m, (LPCSTR)100) : NULL;   // XInputGetStateEx: also reports the guide button
        caps[d] = m ? (GetCaps)GetProcAddress(m, "XInputGetCapabilities") : NULL;
        say("%s: %p GetState %p GetStateEx %p GetCapabilities %p", dlls[d], m, state[d][0], state[d][1], caps[d]);
        for (DWORD i = 0; caps[d] && i < 4; i++) {
            XINPUT_CAPABILITIES c; memset(&c, 0, sizeof c);
            DWORD r = caps[d](i, 0, &c);
            say("%s slot %lu caps: result %lu type %u subtype %u flags %X", dlls[d], i, r, c.Type, c.SubType, c.Flags);
        }
    }
    XINPUT_STATE was[2][2][4]; DWORD wasr[2][2][4];
    memset(was, 0xAB, sizeof was); memset(wasr, 0xFF, sizeof wasr);
    while (GetTickCount() - t0 < 30000) {
        for (int d = 0; d < 2; d++) for (int k = 0; k < 2; k++) for (DWORD i = 0; i < 4 && state[d][k]; i++) {
            XINPUT_STATE s; memset(&s, 0, sizeof s);
            DWORD r = state[d][k](i, &s);
            if (r == wasr[d][k][i] && !memcmp(&s.Gamepad, &was[d][k][i].Gamepad, sizeof s.Gamepad)) continue;
            say("%s %s slot %lu: result %lu packet %lu buttons %04X LX %d LY %d RX %d RY %d LT %u RT %u", dlls[d],
                k ? "GetStateEx" : "GetState", i, r, s.dwPacketNumber, s.Gamepad.wButtons, s.Gamepad.sThumbLX,
                s.Gamepad.sThumbLY, s.Gamepad.sThumbRX, s.Gamepad.sThumbRY, s.Gamepad.bLeftTrigger, s.Gamepad.bRightTrigger);
            wasr[d][k][i] = r; was[d][k][i] = s;
        }
        Sleep(100);
    }
    say("xinputprobe ended");
    fclose(out);
    return 0;
}
