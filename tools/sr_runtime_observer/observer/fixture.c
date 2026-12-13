// Synthetic only. Never place the fixture in a game directory.
#include <windows.h>
#include <stdio.h>
static int green;
static LRESULT CALLBACK messages(HWND w, UINT msg, WPARAM a, LPARAM b) {
    if (msg == WM_PAINT) {
        PAINTSTRUCT ps;
        HDC dc = BeginPaint(w, &ps);
        HBRUSH color = CreateSolidBrush(green ? RGB(0,255,0) : RGB(255,0,0));
        FillRect(dc, &ps.rcPaint, color);
        DeleteObject(color);
        EndPaint(w, &ps);
        return 0;
    }
    if (msg == WM_TIMER) {
        if (a == 1) {
            green = !green;
            InvalidateRect(w, NULL, FALSE);
            UpdateWindow(w);
        } else DestroyWindow(w);
        return 0;
    }
    if (msg == WM_DESTROY) { PostQuitMessage(0); return 0; }
    return DefWindowProcA(w, msg, a, b);
}
int main(void) {
    WNDCLASSA c = {0};
    c.lpfnWndProc = messages;
    c.hInstance = GetModuleHandleA(NULL);
    c.lpszClassName = "UrgalSyntheticRgb565";
    if (!RegisterClassA(&c)) return 1;
    HWND w = CreateWindowA(c.lpszClassName, "Urgal synthetic red-green fixture", WS_POPUP | WS_VISIBLE,
                           0, 0, 640, 480, NULL, NULL, c.hInstance, NULL);
    if (!w || !SetTimer(w, 1, 800, NULL) || !SetTimer(w, 2, 10000, NULL)) return 2;
    UpdateWindow(w);
    printf("FIXTURE_READY %lu\n", GetCurrentProcessId());
    fflush(stdout);
    MSG msg;
    while (GetMessageA(&msg, NULL, 0, 0) > 0) DispatchMessageA(&msg);
    return 0;
}
