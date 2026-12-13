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

enum { GATE_CHALLENGE_SIZE = 35, GATE_ALL = 15 };
static unsigned phase, records;
static unsigned painted_phase = 5, gated_phase = 5, gate_generation;
static unsigned gate_last_phase = 5, gate_last_mask = 16;
static char gate_last_nonce[33];
static int f8_held;
static HANDLE trace, gate_request, gate_receipt, gate_probe;
static unsigned gate_probe_sequence;

static unsigned gate_mask(HWND wnd) {
    return (painted_phase == phase ? 1u : 0u) |
           (GetFocus() == wnd ? 2u : 0u) |
           (GetActiveWindow() == wnd ? 4u : 0u) |
           (GetForegroundWindow() == wnd ? 8u : 0u);
}

/* Diagnostics only: a runner-local fixed record on every gate read.
   Never substitute this for the authenticated nonce/ activation receipt. */
static void probe_gate(unsigned outcome) {
    char line[24];
    DWORD written;
    LARGE_INTEGER pos = {0};
    if (gate_probe == INVALID_HANDLE_VALUE) return;
    int n = snprintf(line, sizeof line, "%u:%08u:%u\n", phase, ++gate_probe_sequence, outcome);
    if (n != 13 || !SetFilePointerEx(gate_probe, pos, NULL, FILE_BEGIN) ||
        !WriteFile(gate_probe, line, (DWORD)n, &written, NULL) || written != (DWORD)n) {
        CloseHandle(gate_probe);
        gate_probe = INVALID_HANDLE_VALUE;
    }
}

static void read_gate(HWND wnd) {
    char request[GATE_CHALLENGE_SIZE], nonce[33], line[96];
    LARGE_INTEGER offset;
    DWORD size, written;
    unsigned mask;
    int length;
    if (phase >= 4 || f8_held) return;
    offset.QuadPart = (LONGLONG)phase * GATE_CHALLENGE_SIZE;
    if (!SetFilePointerEx(gate_request, offset, NULL, FILE_BEGIN)) { probe_gate(1); return; }
    if (!ReadFile(gate_request, request, (DWORD)sizeof request, &size, NULL)) {
        probe_gate(GetLastError() == ERROR_HANDLE_EOF ? 3u : 2u);
        return;
    }
    if (size != (DWORD)sizeof request) { probe_gate(size == 0 ? 3u : 4u); return; }
    if (request[0] != (char)('0' + phase) || request[1] != ':' || request[34] != '\n') {
        probe_gate(5);
        return;
    }
    for (unsigned i = 0; i < 32; ++i) {
        char ch = request[i + 2];
        if (!((ch >= '0' && ch <= '9') || (ch >= 'a' && ch <= 'f'))) {
            probe_gate(5);
            return;
        }
        nonce[i] = ch;
    }
    nonce[32] = '\0';
    mask = gate_mask(wnd);
    gated_phase = mask == GATE_ALL ? phase : 5;
    if (gate_last_phase == phase && gate_last_mask == mask && !strcmp(gate_last_nonce, nonce)) {
        probe_gate(6);
        return;
    }
    if (++gate_generation > 64) ExitProcess(4);
    gate_last_phase = phase;
    gate_last_mask = mask;
    memcpy(gate_last_nonce, nonce, sizeof nonce);
    length = snprintf(line, sizeof line, "%u:%u:%s:%u\n", gate_generation, phase, nonce, mask);
    int ack_ok = length > 0 && (size_t)length < sizeof line &&
                 WriteFile(gate_receipt, line, (DWORD)length, &written, NULL) && written == (DWORD)length;
    probe_gate(6);
    if (!ack_ok) ExitProcess(4);
}

static HANDLE existing_file(const char *variable, DWORD access) {
    char path[MAX_PATH];
    DWORD size = GetEnvironmentVariableA(variable, path, MAX_PATH);
    if (!size || size >= MAX_PATH) return INVALID_HANDLE_VALUE;
    return CreateFileA(path, access, FILE_SHARE_READ | FILE_SHARE_WRITE,
                       NULL, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, NULL);
}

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
    if (msg == WM_KEYDOWN && w == VK_F8) {
        if (l & (1UL << 30)) return 0;
        if (phase >= 4 || f8_held || gated_phase != phase || gate_mask(wnd) != GATE_ALL) {
            mark("reject", phase);
            ExitProcess(4);
        }
        f8_held = 1;
        mark("down", ++phase);
        RedrawWindow(wnd, NULL, NULL, RDW_INVALIDATE | RDW_UPDATENOW);
        if (painted_phase != phase) ExitProcess(4);
        mark("phase", phase);
        return 0;
    }
    if (msg == WM_KEYUP && w == VK_F8) {
        if (!f8_held) {
            mark("reject", phase);
            ExitProcess(4);
        }
        f8_held = 0;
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
        if (!EndPaint(wnd, &ps)) ExitProcess(3);
        painted_phase = phase;
        return 0;
    }
    if (msg == WM_DESTROY) { PostQuitMessage(0); return 0; }
    return DefWindowProcA(wnd, msg, w, l);
}

int WINAPI WinMain(HINSTANCE h, HINSTANCE previous, LPSTR args, int show) {
    (void)previous; (void)show;
    if (*args && strcmp(args, "omit-reveal") != 0) return 2;
    omit_reveal = strcmp(args, "omit-reveal") == 0;
    trace = existing_file("URGAL_SYNTH_TRACE_WIN", FILE_APPEND_DATA);
    gate_request = existing_file("URGAL_SYNTH_GATE_REQ_WIN", GENERIC_READ);
    gate_receipt = existing_file("URGAL_SYNTH_GATE_ACK_WIN", FILE_APPEND_DATA);
    if (trace == INVALID_HANDLE_VALUE || gate_request == INVALID_HANDLE_VALUE ||
        gate_receipt == INVALID_HANDLE_VALUE) return 4;
    gate_probe = existing_file("URGAL_SYNTH_GATE_PROBE_WIN", GENERIC_WRITE);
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
    /* The current fixture is the only writer. Inspect requests directly on
       its UI thread, even if Wine defers low-priority WM_TIMER synthesis or
       the queue stays busy. Wait while idle; bound work between reads. */
    for (;;) {
        MSG msg;
        for (unsigned i = 0; i < 32 && PeekMessageA(&msg, NULL, 0, 0, PM_REMOVE); ++i) {
            if (msg.message == WM_QUIT) return (int)msg.wParam;
            TranslateMessage(&msg);
            DispatchMessageA(&msg);
        }
        read_gate(wnd);
        if (MsgWaitForMultipleObjectsEx(0, NULL, 40, QS_ALLINPUT, MWMO_INPUTAVAILABLE) == WAIT_FAILED)
            return 3;
    }
}
