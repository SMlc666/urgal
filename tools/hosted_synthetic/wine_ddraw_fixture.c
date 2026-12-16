/* Generated Win32 DirectDraw7 only. No game/assets, hooks, or Wine changes. */
#define WIN32_LEAN_AND_MEAN
#define COBJMACROS
#define DIRECTDRAW_VERSION 0x0700
#include <windows.h>
#include <ddraw.h>
#include <stdint.h>

#if !defined(_WIN32) || defined(_WIN64)
#error Use the asset-free i686 Wine fixture toolchain
#endif

enum { W = 640, H = 480 };
static HANDLE receipt, command_file;
static IDirectDrawSurface7 *front, *back;
static DWORD flip_flags;
static BOOL no_withhold;
static BOOL cooperative_source;
static HWND source_hwnd;
static unsigned phase;

static void mark(const char *label)
{
    DWORD n = (DWORD)lstrlenA(label), written = 0;
    if (!WriteFile(receipt, label, n, &written, NULL) || n != written)
        ExitProcess(2);
}

static void require(BOOL ok, const char *refusal)
{
    if (!ok) {
        mark(refusal);
        ExitProcess(3);
    }
}

static uint16_t pixel(unsigned generation, unsigned x, unsigned y)
{
    static const uint16_t frames[][4] = {
        {0xf800, 0x07e0, 0x001f, 0xffff}, {0, 0, 0, 0}, {0x07ff, 0xffe0, 0xf81f, 0x001f},
    };
    return frames[generation][2 * (y >= H / 2) + (x >= W / 2)];
}

static void paint(unsigned generation)
{
    DDSURFACEDESC2 desc = {.dwSize = sizeof(desc)};
    require(IDirectDrawSurface7_Lock(back, NULL, &desc, DDLOCK_WAIT, NULL) == DD_OK, "blocked:lock\n");
    DDPIXELFORMAT *f = &desc.ddpfPixelFormat;
    require(desc.lpSurface && desc.dwWidth == W && desc.dwHeight == H &&
            desc.lPitch >= W * 2 && desc.lPitch <= 4096 &&
            f->dwRGBBitCount == 16 && f->dwFlags == DDPF_RGB &&
            f->dwRBitMask == 0xf800 && f->dwGBitMask == 0x07e0 && f->dwBBitMask == 0x001f,
            "blocked:rgb565_layout\n");
    volatile unsigned char *data = desc.lpSurface;
    for (unsigned y = 0; y < H; y++)
        for (unsigned x = 0; x < W; x++) {
            unsigned p = pixel(generation, x, y);
            data[y * desc.lPitch + x * 2] = p & 255;
            data[y * desc.lPitch + x * 2 + 1] = p >> 8;
        }
    unsigned nonblack = 0;
    for (unsigned y = 0; y < H; y++)
        for (unsigned x = 0; x < W; x++) {
            unsigned p = data[y * desc.lPitch + x * 2] | data[y * desc.lPitch + x * 2 + 1] << 8;
            require(p == pixel(generation, x, y), "blocked:locked_pixels\n");
            nonblack |= p;
        }
    require((nonblack != 0) == (generation != 1), "blocked:locked_pixels\n");
    require(IDirectDrawSurface7_Unlock(back, NULL) == DD_OK, "blocked:unlock\n");
}

static void step(void)
{
    char command, row[64];
    DWORD count = 0;
    require(ReadFile(command_file, &command, 1, &count, NULL) || GetLastError() == ERROR_HANDLE_EOF,
            "blocked:command_read\n");
    if (!count)
        return;
    require(phase < 4 && command == (char)('1' + phase), "blocked:command_order\n");
    phase++;
    if (phase == 3 && no_withhold) {
        mark("no-source:3\n");
        return;
    }
    paint(phase <= 2 ? phase - 1 : 2);
    wsprintfA(row, "source:%u:%s\n", phase, phase == 2 ? "black" : "color");
    mark(row);
    if (phase == 3) {
        mark("withheld:3\n");
        return;
    }
    // Cooperative disposable-Wine test only. The command stream may run
    // after Flip returns, so keep this final-generation tag until teardown.
    if (cooperative_source && phase == 4) {
        char owner[16];
        wsprintfA(owner, "%08lx", (unsigned long)(uintptr_t)source_hwnd);
        require(SetEnvironmentVariableA("URGAL_DDRAW_SOURCE_OWNER", owner)
                && SetEnvironmentVariableA("URGAL_DDRAW_SOURCE_GENERATION","4"), "blocked:source_probe_arm\n");
    }
    require(IDirectDrawSurface7_Flip(front, NULL, flip_flags) == DD_OK, "blocked:flip\n");
    wsprintfA(row, "return:%u\n", phase);
    mark(row);
    DWORD started = GetTickCount();
    HRESULT status;
    do {
        status = IDirectDrawSurface7_GetFlipStatus(front, DDGFS_ISFLIPDONE);
        if (status == DD_OK)
            break;
        require(status == DDERR_WASSTILLDRAWING, "blocked:status\n");
        Sleep(4);
    } while (GetTickCount() - started < 750);
    require(status == DD_OK, "blocked:status_timeout\n");
    wsprintfA(row, "status:%u\n", phase);
    mark(row);
}

static LRESULT CALLBACK wndproc(HWND wnd, UINT message, WPARAM wparam, LPARAM lparam)
{
    if (message == WM_ERASEBKGND)
        return 1;
    if (message == WM_PAINT) {
        PAINTSTRUCT ps;
        BeginPaint(wnd, &ps);
        EndPaint(wnd, &ps);
        return 0;
    }
    if (message == WM_TIMER && wparam == 1) {
        step();
        return 0;
    }
    return DefWindowProcA(wnd, message, wparam, lparam);
}

static HANDLE owned_file(const char *variable, DWORD access)
{
    char path[MAX_PATH];
    DWORD size = GetEnvironmentVariableA(variable, path, MAX_PATH);
    if (!size || size >= MAX_PATH)
        return INVALID_HANDLE_VALUE;
    return CreateFileA(path, access, FILE_SHARE_READ | FILE_SHARE_WRITE, NULL, OPEN_EXISTING,
                       FILE_ATTRIBUTE_NORMAL, NULL);
}


#ifdef URGAL_CUSTOM_VISUAL_MARKER_RVA
#include "wine9_ddraw_source/custom_visual_identity.h"
#endif

/* Only the optional generated relay arm needs a relocated loaded-module base. */
static unsigned long wined3d_base(void)
{
    static const char dll[] = "\\wined3d.dll";
    char expected[MAX_PATH], loaded[MAX_PATH];
    UINT size = GetSystemDirectoryA(expected, MAX_PATH);
    HMODULE module = GetModuleHandleA(dll + 1);
    if (!module || !size || size + sizeof(dll) > MAX_PATH)
        return 0;
    lstrcatA(expected, dll);
    DWORD count = GetModuleFileNameA(module, loaded, MAX_PATH);
    if (!count || count >= MAX_PATH || lstrcmpiA(expected, loaded))
        return 0;
    return (unsigned long)(uintptr_t)module;
}

int WINAPI WinMain(HINSTANCE instance, HINSTANCE previous, LPSTR args, int show)
{
    (void)previous;
    (void)show;
    receipt = owned_file("URGAL_SYNTH_TRACE_WIN", FILE_APPEND_DATA);
    if (receipt == INVALID_HANDLE_VALUE)
        return 2;
    command_file = owned_file("URGAL_SYNTH_DDRAW_CONTROL_WIN", GENERIC_READ);
    require(command_file != INVALID_HANDLE_VALUE, "blocked:command_open\n");
    require(!lstrcmpA(args, "positive") || !lstrcmpA(args, "nosync"), "blocked:profile\n");
    flip_flags = !lstrcmpA(args, "positive") ? 0 : DDFLIP_NOVSYNC;
    char source_opt_in[2];
    cooperative_source = !flip_flags && GetEnvironmentVariableA("URGAL_SYNTH_DDRAW_COOPERATIVE",
            source_opt_in,sizeof(source_opt_in)) == 1 && source_opt_in[0] == '1';
    if (cooperative_source)
        require(!GetEnvironmentVariableA("URGAL_DDRAW_SOURCE_GENERATION",NULL,0)
                && !GetEnvironmentVariableA("URGAL_DDRAW_SOURCE_OWNER",NULL,0), "blocked:source_probe_arm\n");
    char sequence[16];
    DWORD count = GetEnvironmentVariableA("URGAL_SYNTH_DDRAW_SEQUENCE", sequence, sizeof(sequence));
    require(count > 0 && count < sizeof(sequence) &&
            (!lstrcmpA(sequence, "baseline") || !lstrcmpA(sequence, "no-withhold")), "blocked:sequence\n");
    no_withhold = !lstrcmpA(sequence, "no-withhold");

    const char *title = "Urgal Synthetic DirectDraw";
    WNDCLASSA cls = {.lpfnWndProc = wndproc, .hInstance = instance, .lpszClassName = title};
    require(RegisterClassA(&cls), "blocked:window_class\n");
    HWND hwnd = CreateWindowExA(0, title, title, WS_POPUP, 0, 0, W, H, NULL, NULL, instance, NULL);
    require(hwnd != NULL, "blocked:window\n");
    source_hwnd = hwnd;
    ShowWindow(hwnd, SW_SHOW);
    SetForegroundWindow(hwnd);
    SetFocus(hwnd);

    IDirectDraw7 *ddraw;
    require(DirectDrawCreateEx(NULL, (void **)&ddraw, &IID_IDirectDraw7, NULL) == DD_OK,
            "blocked:directdraw\n");
    require(IDirectDraw7_SetCooperativeLevel(ddraw, hwnd, DDSCL_EXCLUSIVE | DDSCL_FULLSCREEN) == DD_OK,
            "blocked:cooperative\n");
    require(IDirectDraw7_SetDisplayMode(ddraw, W, H, 16, 0, 0) == DD_OK, "blocked:display_mode\n");
    DDSURFACEDESC2 caps = {.dwSize = sizeof(caps), .dwFlags = DDSD_CAPS | DDSD_BACKBUFFERCOUNT,
        .dwBackBufferCount = 1, .ddsCaps = {.dwCaps = DDSCAPS_PRIMARYSURFACE | DDSCAPS_COMPLEX | DDSCAPS_FLIP}};
    require(IDirectDraw7_CreateSurface(ddraw, &caps, &front, NULL) == DD_OK, "blocked:primary\n");
    DDSCAPS2 attached = {.dwCaps = DDSCAPS_BACKBUFFER};
    require(IDirectDrawSurface7_GetAttachedSurface(front, &attached, &back) == DD_OK && back != front,
            "blocked:backbuffer\n");
    RECT box;
    require(GetClientRect(hwnd, &box) && box.left == 0 && box.top == 0 && box.right == W && box.bottom == H,
            "blocked:client_extent\n");
#ifdef URGAL_CUSTOM_VISUAL_MARKER_RVA
    /* No ready receipt without the exact custom module in this process.
     * The standalone cold marker smoke is a separate diagnostic. */
    require(custom_visual_identity(), "blocked:custom_module_identity\n");
#endif
    char row[64];
    char relay[2];
    if (GetEnvironmentVariableA("URGAL_SYNTH_DDRAW_GDI_SITE", relay, sizeof(relay)) == 1 && relay[0] == '1')
        wsprintfA(row, "ready:%08lx:%08lx\n", (unsigned long)(uintptr_t)hwnd, wined3d_base());
    else
        wsprintfA(row, "ready:%08lx\n", (unsigned long)(uintptr_t)hwnd);
    mark(row);
    require(SetTimer(hwnd, 1, 16, NULL) != 0, "blocked:timer\n");

    MSG msg;
    while (GetMessageA(&msg, NULL, 0, 0) > 0)
        DispatchMessageA(&msg);
    return 0;
}
