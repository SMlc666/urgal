// Synthetic Win32 GDI API witness. Not WineD3D's internal swapchain copy.
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <stdint.h>

#if !defined(_WIN32) || defined(_WIN64)
#error Use the existing 32-bit Wine fixture toolchain
#endif

enum { WIDTH = 160, HEIGHT = 120, BOX = 32, PX = 60, PY = 40 };
static HWND windows[2];
static HANDLE receipt, control;
static HDC source;
static uint32_t *pixels;
static unsigned phase;
static BOOL armed;

static void mark(const char *line)
{
    DWORD size = (DWORD)lstrlenA(line), written = 0;
    if (!WriteFile(receipt, line, size, &written, NULL) || size != written)
        ExitProcess(3);
}

static unsigned long id(HWND hwnd)
{
    return (unsigned long)(uintptr_t)hwnd;
}

static void sample_command(void)
{
    char command, row[48];
    DWORD count = 0;
    if (!ReadFile(control, &command, 1, &count, NULL)) {
        if (GetLastError() == ERROR_HANDLE_EOF) return;
        mark("control_read_failed\n");
        ExitProcess(4);
    }
    if (!count) return;
    if (phase >= 3 || command != (char)('1' + phase)) {
        mark("control_phase_rejected\n");
        ExitProcess(4);
    }
    ++phase;
    wsprintfA(row, "accepted:%u\n", phase);
    mark(row);

    HWND target = windows[phase == 2 ? 1 : 0];
    HDC dst = GetDC(target);
    if (!dst || WindowFromDC(dst) != target) {
        mark("api_dc_unbound\n");
        if (dst) ReleaseDC(target, dst);
        ExitProcess(5);
    }
    const uint32_t mark_color = phase == 1 ? 0x00ff0000u :
                                phase == 2 ? 0x0000ff00u : 0x000000ffu;
    for (unsigned i = 0; i < BOX * BOX; ++i) pixels[i] = mark_color;
    // Valid owned destination in all cases. The negative uses no source DC.
#ifdef SYNTH_COPYAREA
    // Force the supported same-format window-DC path, not a DIB image upload.
    // Phase 1 paints the generated red source; phase 2 copies from it.
    HDC window_source = phase == 2 ? GetDC(windows[0]) : NULL;
    if (phase == 2 && (!window_source || WindowFromDC(window_source) != windows[0])) {
        mark("api_dc_unbound\n");
        ExitProcess(5);
    }
    BOOL success = BitBlt(dst, PX, PY, BOX, BOX,
                          phase == 2 ? window_source : phase == 3 ? NULL : source,
                          phase == 2 ? PX : 0, phase == 2 ? PY : 0, SRCCOPY);
    if (window_source && !ReleaseDC(windows[0], window_source)) {
        mark("api_flush_or_release_failed\n");
        ExitProcess(6);
    }
#else
    BOOL success = BitBlt(dst, PX, PY, BOX, BOX, phase == 3 ? NULL : source, 0, 0, SRCCOPY);
#endif
    BOOL flushed = GdiFlush();
    if (!ReleaseDC(target, dst) || (success && !flushed)) {
        mark("api_flush_or_release_failed\n");
        ExitProcess(6);
    }
    wsprintfA(row, "phase:%u:%08lx:%u\n", phase, id(target), success ? 1u : 0u);
    mark(row);
}

static LRESULT CALLBACK proc(HWND hwnd, UINT msg, WPARAM key, LPARAM lp)
{
    if (msg == WM_ERASEBKGND) return 1;
    if (msg == WM_PAINT) {
        PAINTSTRUCT ps;
        BeginPaint(hwnd, &ps);
        EndPaint(hwnd, &ps);
        return 0;
    }
    if (msg == WM_TIMER && key == 1 && hwnd == windows[0]) {
        if (!armed) {
            armed = TRUE;
            mark("armed\n");
        }
        sample_command();
        return 0;
    }
    return DefWindowProcA(hwnd, msg, key, lp);
}

int WINAPI WinMain(HINSTANCE instance, HINSTANCE prior, LPSTR args, int show)
{
    WNDCLASSA cls = {0};
    BITMAPINFO bitmap = {0};
    char path[MAX_PATH], row[48];
    MSG msg;
    (void)prior; (void)args; (void)show;
    DWORD size = GetEnvironmentVariableA("URGAL_SYNTH_TRACE_WIN", path, MAX_PATH);
    if (!size || size >= MAX_PATH) return 2;
    receipt = CreateFileA(path, FILE_APPEND_DATA, FILE_SHARE_READ | FILE_SHARE_WRITE,
                          NULL, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, NULL);
    if (receipt == INVALID_HANDLE_VALUE) return 2;
    size = GetEnvironmentVariableA("URGAL_SYNTH_GDI_CONTROL_WIN", path, MAX_PATH);
    if (!size || size >= MAX_PATH) return 2;
    control = CreateFileA(path, GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE,
                          NULL, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, NULL);
    if (control == INVALID_HANDLE_VALUE) return 2;
    cls.lpfnWndProc = proc;
    cls.hInstance = instance;
    cls.lpszClassName = "UrgalSyntheticWineGdi";
    if (!RegisterClassA(&cls)) return 2;

    const char *titles[] = {"Urgal Synthetic GDI A", "Urgal Synthetic GDI B"};
    for (unsigned i = 0; i < 2; ++i) {
        windows[i] = CreateWindowExA(WS_EX_APPWINDOW, cls.lpszClassName, titles[i],
                WS_POPUP | WS_VISIBLE, 20 + (int)i * 250, 30, WIDTH, HEIGHT,
                NULL, NULL, instance, NULL);
        if (!windows[i]) return 2;
        UpdateWindow(windows[i]);
        HDC dc = GetDC(windows[i]);
        if (!dc || !PatBlt(dc, 0, 0, WIDTH, HEIGHT, BLACKNESS) ||
                !ReleaseDC(windows[i], dc)) return 2;
    }
    bitmap.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    bitmap.bmiHeader.biWidth = BOX;
    bitmap.bmiHeader.biHeight = -BOX;
    bitmap.bmiHeader.biPlanes = 1;
    bitmap.bmiHeader.biBitCount = 32;
    bitmap.bmiHeader.biCompression = BI_RGB;
    void *data = NULL;
    source = CreateCompatibleDC(NULL);
    HBITMAP image = CreateDIBSection(NULL, &bitmap, DIB_RGB_COLORS, &data, NULL, 0);
    if (!source || !image || !data) return 2;
    HGDIOBJ old = SelectObject(source, image);
    if (!old || old == HGDI_ERROR || !GdiFlush()) return 2;
    pixels = data;

    wsprintfA(row, "ready:%08lx:%08lx\n", id(windows[0]), id(windows[1]));
    mark(row);
    // An owned timer drives the API test; it does not depend on physical input.
    if (!SetTimer(windows[0], 1, 25, NULL)) return 2;
    BOOL result;
    while ((result = GetMessageA(&msg, NULL, 0, 0)) > 0) DispatchMessageA(&msg);
    SelectObject(source, old);
    DeleteObject(image);
    DeleteDC(source);
    CloseHandle(control);
    CloseHandle(receipt);
    return result == 0 ? 0 : 7;
}
