// Does Direct3D 11 (DXMT on Metal here) leave the CPU flushing denormals? Mathf.Epsilon (1.4e-45) * 8 must stay
// 0x00000008 with MXCSR's FTZ/DAZ off. Checked before the device, after it, after each of a few Presents, after an
// MXCSR rewrite, and on a second thread. Writes C:\d3dfzprobe.txt.
// Build: x86_64-w64-mingw32-gcc -O1 -mwindows -static -o d3dfzprobe.exe d3dfzprobe.c -ld3d11 -ldxgi
#define COBJMACROS
#include <windows.h>
#include <d3d11.h>
#include <stdio.h>
#include <string.h>
#include <xmmintrin.h>
static FILE *out;
static volatile float eps = 1.401298e-45f, eight = 8.0f;
static void check(const char *when) {
    float r = eps * eight; unsigned u; memcpy(&u, &r, 4);
    fprintf(out, "%-36s mxcsr %08x  eps*8 %08x %s\n", when, _mm_getcsr(), u, u == 8 ? "ok" : "FLUSHED"); fflush(out);
}
static DWORD WINAPI other(void *p) { check("on a second thread"); return 0; }
static LRESULT CALLBACK wnd(HWND h, UINT m, WPARAM w, LPARAM l) { return DefWindowProcA(h, m, w, l); }
int WINAPI WinMain(HINSTANCE inst, HINSTANCE prev, LPSTR cmd, int show) {
    out = fopen("C:\\d3dfzprobe.txt", "w");
    check("at start");
    WNDCLASSA c = {0}; c.lpfnWndProc = wnd; c.hInstance = inst; c.lpszClassName = "fz"; RegisterClassA(&c);
    HWND h = CreateWindowA("fz", "fz", WS_POPUP | WS_VISIBLE, 0, 0, 640, 480, 0, 0, inst, 0);
    check("after a window");
    DXGI_SWAP_CHAIN_DESC sd = {0};
    sd.BufferCount = 2; sd.BufferDesc.Width = 640; sd.BufferDesc.Height = 480; sd.BufferDesc.Format = DXGI_FORMAT_R8G8B8A8_UNORM;
    sd.BufferUsage = DXGI_USAGE_RENDER_TARGET_OUTPUT; sd.OutputWindow = h; sd.SampleDesc.Count = 1; sd.Windowed = TRUE;
    sd.SwapEffect = DXGI_SWAP_EFFECT_FLIP_DISCARD;
    ID3D11Device *dev = NULL; ID3D11DeviceContext *ctx = NULL; IDXGISwapChain *sc = NULL;
    HRESULT hr = D3D11CreateDeviceAndSwapChain(NULL, D3D_DRIVER_TYPE_HARDWARE, NULL, 0, NULL, 0, D3D11_SDK_VERSION, &sd, &sc, &dev, NULL, &ctx);
    fprintf(out, "D3D11CreateDeviceAndSwapChain: %08lx\n", (unsigned long)hr);
    check("after the device");
    if (SUCCEEDED(hr)) {
        ID3D11Texture2D *bb = NULL; ID3D11RenderTargetView *rtv = NULL;
        IDXGISwapChain_GetBuffer(sc, 0, &IID_ID3D11Texture2D, (void **)&bb);
        ID3D11Device_CreateRenderTargetView(dev, (ID3D11Resource *)bb, NULL, &rtv);
        float col[4] = {0, 0.6f, 0.2f, 1};
        for (int i = 0; i < 30; i++) {
            ID3D11DeviceContext_ClearRenderTargetView(ctx, rtv, col);
            IDXGISwapChain_Present(sc, 1, 0);
            if (i == 0 || i == 1 || i == 29) { char s[40]; sprintf(s, "after Present %d", i + 1); check(s); }
            MSG msg; while (PeekMessageA(&msg, 0, 0, 0, PM_REMOVE)) DispatchMessageA(&msg);
        }
    }
    unsigned mx = _mm_getcsr(); _mm_setcsr(mx); check("after MXCSR written back");
    _mm_setcsr(mx | 0x8040); _mm_setcsr(mx); check("after MXCSR FTZ on, then off");
    HANDLE t = CreateThread(NULL, 0, other, NULL, 0, NULL); WaitForSingleObject(t, 5000);
    fprintf(out, "d3dfzprobe ended\n"); fclose(out);
    return 0;
}
