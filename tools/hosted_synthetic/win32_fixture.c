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

enum { GATE_CHALLENGE_SIZE = 35, GATE_ALL = 15, DIAG_PHASES = 4, DIAG_MILESTONE_BITS = 6 };
enum {
    DIAG_PEEK_ENTER = 1u << 0, DIAG_PEEK_RETURN = 1u << 1,
    DIAG_READ_ENTER = 1u << 2, DIAG_READ_RETURN = 1u << 3,
    DIAG_VALID_REQUEST = 1u << 4, DIAG_RECEIPT_WRITTEN = 1u << 5
};
enum {
    UI_PEEK = 1, UI_GATE, UI_WAIT, UI_WAIT_FAILED, UI_TRANSLATE, UI_DISPATCH,
    UI_CALLBACK, UI_DEFAULT_PROC, UI_PAINT_BEGIN, UI_PAINT_DRAW, UI_PAINT_END, UI_STARTUP
};
enum {
    GATE_NOT_TRIED, GATE_SEEK, GATE_SEEK_FAILED, GATE_READ, GATE_READ_FAILED,
    GATE_EMPTY, GATE_SHORT, GATE_WRONG_PHASE, GATE_MALFORMED, GATE_QUERY_BITS,
    GATE_ACK_WRITE, GATE_ACKED, GATE_BLOCKED, GATE_ACK_UNCHANGED, GATE_ACK_FAILED
};
static unsigned phase, records;
static unsigned painted_phase = 5, gated_phase = 5, gate_generation;
static unsigned gate_last_phase = 5, gate_last_mask = 16;
static char gate_last_nonce[33];
static int f8_held;
static HANDLE trace, gate_request, gate_receipt;
static volatile LONG *gate_diagnostic;
static unsigned diagnostic_serial, ui_step, gate_step[DIAG_PHASES], milestones;

_Static_assert(UI_STARTUP < 16 && GATE_ACK_FAILED < 16, "diagnostic nibbles must fit");
_Static_assert(DIAG_PHASES * DIAG_MILESTONE_BITS <= 32, "sticky milestones must fit in one word");

/* Non-authoritative telemetry only: one aligned atomic word per phase.
   Upper 24 bits are a saturating operation serial, then 4 bits each
   of UI/I/O stage. Distinct visits to the same call leave new
   evidence. Never record message data, challenge bytes, PID/HWND/path. */
static void diagnostic(void) {
    if (gate_diagnostic && phase < DIAG_PHASES) {
        if (diagnostic_serial < 0xffffffu) ++diagnostic_serial;
        InterlockedExchange(&gate_diagnostic[phase],
                            (LONG)((diagnostic_serial << 8) | (ui_step << 4) | gate_step[phase]));
    }
}

/* One additional atomically published word, six sticky bits per phase.
   This distinguishes a first call that never returned from a later stall
   at the same label. The existing UI thread is the only writer. */
static void reached(unsigned owner_phase, unsigned flag) {
    if (!gate_diagnostic || owner_phase >= DIAG_PHASES) return;
    unsigned bit = flag << (owner_phase * DIAG_MILESTONE_BITS);
    if (!(milestones & bit)) {
        milestones |= bit;
        InterlockedExchange(&gate_diagnostic[DIAG_PHASES], (LONG)milestones);
    }
}

static void ui_progress(unsigned step) {
    ui_step = step;
    diagnostic();
}

static void gate_progress(unsigned step) {
    if (phase < DIAG_PHASES) {
        gate_step[phase] = step;
        diagnostic();
    }
}

static unsigned gate_mask(HWND wnd) {
    return (painted_phase == phase ? 1u : 0u) |
           (GetFocus() == wnd ? 2u : 0u) |
           (GetActiveWindow() == wnd ? 4u : 0u) |
           (GetForegroundWindow() == wnd ? 8u : 0u);
}

static void read_gate(HWND wnd) {
    char request[GATE_CHALLENGE_SIZE], nonce[33], line[96];
    LARGE_INTEGER offset;
    DWORD size, written;
    unsigned mask;
    int length;
    if (phase >= DIAG_PHASES) return;
    if (f8_held) {
        gate_progress(GATE_BLOCKED);
        return;
    }
    offset.QuadPart = (LONGLONG)phase * GATE_CHALLENGE_SIZE;
    gate_progress(GATE_SEEK);
    if (!SetFilePointerEx(gate_request, offset, NULL, FILE_BEGIN)) {
        gate_progress(GATE_SEEK_FAILED);
        return;
    }
    gate_progress(GATE_READ);
    reached(phase, DIAG_READ_ENTER);
    BOOL read = ReadFile(gate_request, request, (DWORD)sizeof request, &size, NULL);
    DWORD error = read ? ERROR_SUCCESS : GetLastError();
    reached(phase, DIAG_READ_RETURN);
    if (!read) {
        /* Wine may report regular-file EOF before the observer arms. */
        gate_progress(error == ERROR_HANDLE_EOF ? GATE_EMPTY : GATE_READ_FAILED);
        return;
    }
    if (size != (DWORD)sizeof request) {
        gate_progress(size == 0 ? GATE_EMPTY : GATE_SHORT);
        return;
    }
    if (request[0] != (char)('0' + phase)) {
        gate_progress(GATE_WRONG_PHASE);
        return;
    }
    if (request[1] != ':' || request[34] != '\n') {
        gate_progress(GATE_MALFORMED);
        return;
    }
    for (unsigned i = 0; i < 32; ++i) {
        char ch = request[i + 2];
        if (!((ch >= '0' && ch <= '9') || (ch >= 'a' && ch <= 'f'))) {
            gate_progress(GATE_MALFORMED);
            return;
        }
        nonce[i] = ch;
    }
    nonce[32] = '\0';
    reached(phase, DIAG_VALID_REQUEST);
    gate_progress(GATE_QUERY_BITS);
    mask = gate_mask(wnd);
    gated_phase = mask == GATE_ALL ? phase : 5;
    if (gate_last_phase == phase && gate_last_mask == mask && !strcmp(gate_last_nonce, nonce)) {
        gate_progress(GATE_ACK_UNCHANGED);
        return;
    }
    if (++gate_generation > 64) ExitProcess(4);
    gate_last_phase = phase;
    gate_last_mask = mask;
    memcpy(gate_last_nonce, nonce, sizeof nonce);
    length = snprintf(line, sizeof line, "%u:%u:%s:%u\n", gate_generation, phase, nonce, mask);
    gate_progress(GATE_ACK_WRITE);
    if (length < 1 || (size_t)length >= sizeof line ||
        !WriteFile(gate_receipt, line, (DWORD)length, &written, NULL) || written != (DWORD)length) {
        gate_progress(GATE_ACK_FAILED);
        ExitProcess(4);
    }
    reached(phase, DIAG_RECEIPT_WRITTEN);
    gate_progress(GATE_ACKED);
}

static HANDLE existing_file(const char *variable, DWORD access) {
    char path[MAX_PATH];
    DWORD size = GetEnvironmentVariableA(variable, path, MAX_PATH);
    if (!size || size >= MAX_PATH) return INVALID_HANDLE_VALUE;
    return CreateFileA(path, access, FILE_SHARE_READ | FILE_SHARE_WRITE,
                       NULL, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, NULL);
}

static void open_diagnostic(void) {
    HANDLE file = existing_file("URGAL_SYNTH_GATE_DIAG_WIN", GENERIC_READ | GENERIC_WRITE);
    if (file == INVALID_HANDLE_VALUE) return;
    LARGE_INTEGER size;
    const SIZE_T bytes = (DIAG_PHASES + 1) * sizeof(LONG);
    if (!GetFileSizeEx(file, &size) || size.QuadPart != (LONGLONG)bytes) {
        CloseHandle(file);
        return;
    }
    HANDLE mapping = CreateFileMappingA(file, NULL, PAGE_READWRITE, 0, 0, NULL);
    if (mapping) {
        gate_diagnostic = (volatile LONG *)MapViewOfFile(mapping, FILE_MAP_WRITE, 0, 0, bytes);
        CloseHandle(mapping);
    }
    CloseHandle(file);
}

static void mark(const char *part, unsigned number) {
    char line[24];
    DWORD written;
    int size;
    /* ready, one completed startup pump, and three records per F8. */
    if (++records > 14) ExitProcess(4);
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

static LRESULT handle_message(HWND wnd, UINT msg, WPARAM w, LPARAM l) {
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
        ui_progress(UI_PAINT_BEGIN);
        HDC dc = BeginPaint(wnd, &ps);
        ui_progress(UI_PAINT_DRAW);
        FillRect(dc, &ps.rcPaint, GetStockObject(BLACK_BRUSH));
        for (unsigned i = 0; i < sizeof probes/sizeof *probes; i++) {
            RECT area = {probes[i].x-12, probes[i].y-12, probes[i].x+12, probes[i].y+12};
            HBRUSH b = CreateSolidBrush(swatch(i));
            if (!b) ExitProcess(3);
            FillRect(dc, &area, b);
            DeleteObject(b);
        }
        ui_progress(UI_PAINT_END);
        if (!EndPaint(wnd, &ps)) ExitProcess(3);
        painted_phase = phase;
        return 0;
    }
    if (msg == WM_DESTROY) { PostQuitMessage(0); return 0; }
    ui_progress(UI_DEFAULT_PROC);
    return DefWindowProcA(wnd, msg, w, l);
}

static LRESULT CALLBACK handler(HWND wnd, UINT msg, WPARAM w, LPARAM l) {
    /* PeekMessage and other Win32 calls can enter this procedure before
       returning to the caller. Restore the enclosing marker on return. */
    unsigned before = ui_step;
    ui_progress(UI_CALLBACK);
    LRESULT value = handle_message(wnd, msg, w, l);
    ui_progress(before);
    return value;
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
    open_diagnostic();
    mark("ready", 0);
    ui_progress(UI_STARTUP);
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
    BOOL pump_marked = FALSE;
    for (;;) {
        MSG msg;
        for (unsigned i = 0; i < 32; ++i) {
            unsigned peek_phase = phase;
            ui_progress(UI_PEEK);
            reached(peek_phase, DIAG_PEEK_ENTER);
            BOOL message = PeekMessageA(&msg, NULL, 0, 0, PM_REMOVE);
            reached(peek_phase, DIAG_PEEK_RETURN); /* Also true for an empty queue. */
            if (!pump_marked) {
                mark("pump", 0); /* Separates host focus from the first actual Peek. */
                pump_marked = TRUE;
            }
            if (!message) break;
            if (msg.message == WM_QUIT) return (int)msg.wParam;
            ui_progress(UI_TRANSLATE);
            TranslateMessage(&msg);
            ui_progress(UI_DISPATCH);
            DispatchMessageA(&msg);
        }
        ui_progress(UI_GATE);
        read_gate(wnd);
        ui_progress(UI_WAIT);
        if (MsgWaitForMultipleObjectsEx(0, NULL, 40, QS_ALLINPUT, MWMO_INPUTAVAILABLE) == WAIT_FAILED) {
            ui_progress(UI_WAIT_FAILED);
            return 3;
        }
    }
}
