// Public original synthetic source; no proprietary code, graphics or inputs.
#include <windows.h>
#include <string.h>
#include <stdio.h>

#ifndef _WIN32
#error This fixture requires a Windows target
#endif
#ifdef _WIN64
#error This fixture must exercise 32-bit Wine
#endif

static unsigned phase, records;
static HANDLE trace;

static void mark(const char *part, unsigned number) {
    char line[24];
    DWORD written;
    int size;
    if (++records > 13) ExitProcess(4);
    size = snprintf(line, sizeof(line), "%s:%u\n", part, number);
    if (size < 1 || (size_t)size >= sizeof(line) ||
        !WriteFile(trace, line, (DWORD)size, &written, NULL) || written != (DWORD)size)
        ExitProcess(4);
}

static int omit_reveal;
static const POINT probes[] = {{50,120}, {250,120}, {550,120}, {430,445}};

/* Each distinguished region is an authored flat swatch, not a screenshot.
   Derivation and tolerances live independently in observe.py. */
static COLORREF swatch(unsigned x) {
    switch (phase) {
    case 0: return RGB(32,80,190);
    case 1: return x == 3 ? RGB(240,240,240) : RGB(0,0,0);
    case 2: return x == 3 ? RGB(250,35,210) : RGB(0,0,0);
    case 3:
        if (omit_reveal) return x == 3 ? RGB(250,35,210) : RGB(0,0,0);
        if (x == 0) return RGB(0,0,0);
        if (x == 1) return RGB(108,62,32);
        break;
    }
    return RGB(180,104,54);
}

static LRESULT CALLBACK handler(HWND wnd, UINT msg, WPARAM w, LPARAM l) {
    if (msg == WM_KEYDOWN && w == VK_F8 && !(l & (1UL << 30))) {
        if (phase >= 4) ExitProcess(4);
        mark("down", ++phase);
        RedrawWindow(wnd, NULL, NULL, RDW_INVALIDATE | RDW_UPDATENOW);
        mark("phase", phase);
        return 0;
    }
    if (msg == WM_KEYUP && w == VK_F8) {
        mark("up", phase);
        return 0;
    }
    if (msg == WM_PAINT) {
        PAINTSTRUCT ps;
        HDC dc = BeginPaint(wnd, &ps);
        FillRect(dc, &ps.rcPaint, GetStockObject(BLACK_BRUSH));
        for (unsigned i = 0; i < sizeof probes/sizeof *probes; i++) {
            RECT area = {probes[i].x-12, probes[i].y-12, probes[i].x+12, probes[i].y+12};
            HBRUSH b = CreateSolidBrush(swatch(i));
            if (!b) ExitProcess(3);
            FillRect(dc, &area, b);
            DeleteObject(b);
        }
        EndPaint(wnd, &ps);
        return 0;
    }
    if (msg == WM_DESTROY) { PostQuitMessage(0); return 0; }
    return DefWindowProcA(wnd, msg, w, l);
}

int WINAPI WinMain(HINSTANCE h, HINSTANCE previous, LPSTR args, int show) {
    (void)previous; (void)show;
    if (*args && strcmp(args, "omit-reveal") != 0) return 2;
    omit_reveal = strcmp(args, "omit-reveal") == 0;
    char trace_path[MAX_PATH];
    DWORD size = GetEnvironmentVariableA("URGAL_SYNTH_TRACE_WIN", trace_path, MAX_PATH);
    if (!size || size >= MAX_PATH) return 4;
    trace = CreateFileA(trace_path, FILE_APPEND_DATA, FILE_SHARE_READ | FILE_SHARE_WRITE,
                        NULL, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, NULL);
    if (trace == INVALID_HANDLE_VALUE) return 4;
    mark("ready", 0);
    WNDCLASSA cls = {0};
    cls.lpfnWndProc = handler;
    cls.hInstance = h;
    cls.lpszClassName = "UrgalSynthetic";
    if (!RegisterClassA(&cls)) return 3;
    HWND wnd = CreateWindowExA(0, cls.lpszClassName, "Urgal Synthetic Win32",
                              WS_POPUP, 0, 0, 640, 480, NULL, NULL, h, NULL);
    if (!wnd) return 3;
    ShowWindow(wnd, SW_SHOW);
    UpdateWindow(wnd);
    MSG msg;
    int next;
    while ((next = GetMessageA(&msg, NULL, 0, 0)) > 0) {
        TranslateMessage(&msg); DispatchMessageA(&msg);
    }
    return next < 0 ? 3 : (int)msg.wParam;
}
