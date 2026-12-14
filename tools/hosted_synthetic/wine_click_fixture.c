// Generated Windows input witness; no original assets, code, or window names.
#define WIN32_LEAN_AND_MEAN
#include <windows.h>

#ifndef _WIN32
#error This fixture requires a Windows target
#endif
#ifdef _WIN64
#error This fixture must exercise 32-bit Wine
#endif

static HANDLE receipt;
static unsigned state;
static BOOL painted, ready;

static void mark(const char *line) {
    DWORD len = (DWORD)lstrlenA(line);
    DWORD wrote = 0;
    if (!WriteFile(receipt, line, len, &wrote, NULL) || wrote != len) ExitProcess(3);
}

static LRESULT CALLBACK window_proc(HWND hwnd, UINT msg, WPARAM w, LPARAM l) {
    if (msg == WM_PAINT) {
        PAINTSTRUCT ps;
        HDC dc = BeginPaint(hwnd, &ps);
        FillRect(dc, &ps.rcPaint, (HBRUSH)GetStockObject(BLACK_BRUSH));
        EndPaint(hwnd, &ps);
        painted = TRUE;
        return 0;
    }
    if (msg == WM_TIMER && w == 1) {
        if (painted && !ready && GetFocus() == hwnd && GetActiveWindow() == hwnd &&
            GetForegroundWindow() == hwnd) {
            ready = TRUE;
            KillTimer(hwnd, 1);
            mark("ready:0\n");
        }
        return 0;
    }
    if (msg == WM_LBUTTONDOWN || msg == WM_LBUTTONUP) {
        if (!ready || GetFocus() != hwnd || GetForegroundWindow() != hwnd ||
            (short)LOWORD(l) != 80 || (short)HIWORD(l) != 48 ||
            (msg == WM_LBUTTONDOWN ? state != 0 : state != 1))
            ExitProcess(4);
        if (msg == WM_LBUTTONDOWN) {
            state = 1;
            mark("down:1\n");
            mark("phase:1\n");
        } else {
            state = 2;
            mark("up:1\n");
        }
        return 0;
    }
    return DefWindowProcA(hwnd, msg, w, l);
}

int WINAPI WinMain(HINSTANCE instance, HINSTANCE prior, LPSTR args, int show) {
    char path[MAX_PATH];
    WNDCLASSA cls = {0};
    MSG msg;
    (void)prior; (void)args; (void)show;
    DWORD length = GetEnvironmentVariableA("URGAL_SYNTH_TRACE_WIN", path, MAX_PATH);
    if (!length || length >= MAX_PATH) return 2;
    receipt = CreateFileA(path, FILE_APPEND_DATA, FILE_SHARE_READ | FILE_SHARE_WRITE,
                          NULL, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, NULL);
    if (receipt == INVALID_HANDLE_VALUE) return 2;
    cls.lpfnWndProc = window_proc;
    cls.hInstance = instance;
    cls.lpszClassName = "UrgalSyntheticClickFixture";
    if (!RegisterClassA(&cls)) return 2;
    HWND hwnd = CreateWindowExA(WS_EX_APPWINDOW, cls.lpszClassName, "Urgal Synthetic Wine Click",
                                WS_POPUP | WS_VISIBLE, 0, 0, 640, 480, NULL, NULL, instance, NULL);
    if (!hwnd || !SetTimer(hwnd, 1, 25, NULL)) return 2;
    while (GetMessageA(&msg, NULL, 0, 0) > 0) DispatchMessageA(&msg);
    CloseHandle(receipt);
    return 0;
}
