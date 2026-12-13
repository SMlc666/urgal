// Passive out-of-process SR window witness. No game code or memory access.
// This library is normally linked only by sr_observer.exe in the test prefix.
#include "sr_probe.h"
#include <bcrypt.h>
#include <stdio.h>
#include <stdint.h>
#include <string.h>

#define LIMIT 32
#define MAX_AREA (1920u * 1080u)
typedef struct {
    HWND win;
    LONG x, y, w, h;
    int visible;
    DWORD seen;
} Window;
typedef struct {
    DWORD filter, tick, samples, frames, matched, errors;
    BCRYPT_ALG_HANDLE hash;
    Window targets[LIMIT];
} Run;

static void begin(const char *what) {
    printf("{\"v\":1,\"event\":\"%s\",\"pid\":%lu,\"tick_ms\":%llu",
           what, GetCurrentProcessId(), (unsigned long long)GetTickCount64());
}
static void finish(void) { puts("}"); fflush(stdout); }

static int digest(BCRYPT_ALG_HANDLE alg, const unsigned char *bgra, DWORD count, char out[65]) {
    unsigned char chunk[4096], result[32];
    static const char hex[] = "0123456789abcdef";
    BCRYPT_HASH_HANDLE hash = NULL;
    if (BCryptCreateHash(alg, &hash, NULL, 0, NULL, 0, 0)) return 0;
    DWORD used = 0;
    int ok = 0;
    for (DWORD i = 0; i < count; ++i, bgra += 4) {
        unsigned pixel = ((bgra[2] & 248u) << 8) | ((bgra[1] & 252u) << 3) | (bgra[0] >> 3);
        chunk[used++] = (BYTE)pixel;
        chunk[used++] = (BYTE)(pixel >> 8);
        if (used == sizeof chunk || i + 1 == count) {
            if (BCryptHashData(hash, chunk, used, 0)) goto done;
            used = 0;
        }
    }
    if (BCryptFinishHash(hash, result, sizeof result, 0)) goto done;
    for (unsigned i = 0; i < sizeof result; ++i) {
        out[2*i] = hex[result[i] >> 4];
        out[2*i+1] = hex[result[i] & 15];
    }
    out[64] = 0;
    ok = 1;
done:
    BCryptDestroyHash(hash);
    return ok;
}

static int capture(BCRYPT_ALG_HANDLE alg, HWND w, LONG width, LONG height, char result[65]) {
    // Only hash the confirmed SR client, never the desktop, filenames or pixel bytes.
    if (width <= 0 || height <= 0 || width > 4096 || height > 4096 ||
        (DWORD)width * (DWORD)height > MAX_AREA) return 0;
    BITMAPINFO bmi = {0};
    bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    bmi.bmiHeader.biWidth = width;
    bmi.bmiHeader.biHeight = -height; // top down
    bmi.bmiHeader.biPlanes = 1;
    bmi.bmiHeader.biBitCount = 32;
    HDC dc = GetDC(w);
    if (!dc) return 0;
    HDC mem = CreateCompatibleDC(dc);
    void *pixels = NULL;
    HBITMAP bitmap = mem ? CreateDIBSection(dc, &bmi, DIB_RGB_COLORS, &pixels, NULL, 0) : NULL;
    HGDIOBJ old = bitmap ? SelectObject(mem, bitmap) : NULL;
    int ok = 0;
    if (old && old != HGDI_ERROR && pixels) {
        memset(pixels, 0, (size_t)width * (size_t)height * 4);
        if (BitBlt(mem, 0, 0, width, height, dc, 0, 0, SRCCOPY) && GdiFlush())
            ok = digest(alg, pixels, (DWORD)width * (DWORD)height, result);
        SelectObject(mem, old);
    }
    if (bitmap) DeleteObject(bitmap);
    if (mem) DeleteDC(mem);
    ReleaseDC(w, dc);
    return ok;
}

static int is_sr(DWORD pid) {
    HANDLE proc = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
    if (!proc) return 0;
    WCHAR path[1024];
    DWORD size = sizeof path / sizeof path[0];
    BOOL named = QueryFullProcessImageNameW(proc, 0, path, &size);
    CloseHandle(proc);
    if (!named) return 0;
    const WCHAR *base = wcsrchr(path, L'\\');
    return lstrcmpiW(base ? base + 1 : path, L"SR.exe") == 0;
}

static void geometry(const Window *win, DWORD pid, DWORD tid) {
    char cls[96] = {0};
    GetClassNameA(win->win, cls, sizeof cls);
    for (char *p = cls; *p; ++p)
        if (*p < 32 || *p > 126 || *p == '"' || *p == '\\') *p = '_';
    printf(",\"target_pid\":%lu,\"target_tid\":%lu,\"hwnd\":%lu,\"x\":%ld,\"y\":%ld,"
           "\"width\":%ld,\"height\":%ld,\"visible\":%s,\"class\":\"%s\"",
           pid, tid, (DWORD)(uintptr_t)win->win, win->x, win->y, win->w, win->h,
           win->visible ? "true" : "false", cls);
}

static BOOL CALLBACK inspect(HWND w, LPARAM user) {
    Run *r = (Run *)user;
    DWORD pid = 0;
    DWORD tid = GetWindowThreadProcessId(w, &pid);
    if (!tid || !pid || (r->filter && pid != r->filter) || !is_sr(pid)) return TRUE;
    RECT rect;
    POINT origin = {0};
    if (!GetClientRect(w, &rect) || !ClientToScreen(w, &origin)) return TRUE;
    Window *slot = NULL;
    for (unsigned i = 0; i < LIMIT; ++i) {
        Window *item = r->targets + i;
        if (item->win == w) { slot = item; break; }
        if (!slot && !item->win) slot = item;
    }
    if (!slot) { r->errors++; return TRUE; }
    Window now = {w, origin.x, origin.y, rect.right-rect.left, rect.bottom-rect.top,
                  !!IsWindowVisible(w), r->tick};
    ++r->matched;
    if (!slot->win || slot->x != now.x || slot->y != now.y || slot->w != now.w ||
        slot->h != now.h || slot->visible != now.visible) {
        begin("window_seen");
        geometry(&now, pid, tid);
        finish();
    }
    *slot = now;
    if (!now.visible || IsIconic(w) || now.w <= 0 || now.h <= 0) return TRUE;
    GUITHREADINFO ui = {0};
    ui.cbSize = sizeof ui;
    BOOL have_ui = GetGUIThreadInfo(tid, &ui);
    HWND foreground = GetForegroundWindow();
    int focused = have_ui && foreground == w && (ui.hwndFocus == w || IsChild(w, ui.hwndFocus));
    POINT cursor;
    int in_client = GetCursorPos(&cursor) && ScreenToClient(w, &cursor) && PtInRect(&rect, cursor);
    int left = focused && in_client ? (GetAsyncKeyState(VK_LBUTTON) & 0x8000) != 0 : -1;
    ULONGLONG start = GetTickCount64();
    char sha[65];
    int ok = capture(r->hash, w, now.w, now.h, sha);
    begin(ok ? "window_frame" : "capture_failed");
    geometry(&now, pid, tid);
    printf(",\"focused\":%s,\"foreground\":%s,\"left_down\":%s,\"capture\":%s,"
           "\"sample_start_ms\":%llu,\"capture_ms\":%llu",
           focused ? "true" : "false", foreground == w ? "true" : "false",
           left < 0 ? "null" : left ? "true" : "false",
           !have_ui ? "null" : (ui.hwndCapture == w || IsChild(w, ui.hwndCapture)) ? "true" : "false",
           (unsigned long long)start, (unsigned long long)(GetTickCount64()-start));
    if (in_client && focused) printf(",\"cursor_x\":%ld,\"cursor_y\":%ld", cursor.x, cursor.y);
    else fputs(",\"cursor_x\":null,\"cursor_y\":null", stdout);
    if (ok) {
        printf(",\"frame_hash\":\"%s\"", sha);
        r->frames++;
    } else r->errors++;
    finish();
    return TRUE;
}

static int check(BCRYPT_ALG_HANDLE alg) {
    const BYTE pixels[] = {0,0,255,0, 0,255,0,0, 255,0,0,0, 255,255,255,0, 0,0,0,0, 128,128,128,0};
    char sha[65] = {0};
    int ok = digest(alg, pixels, 6, sha) &&
        !strcmp(sha, "671cdf6509fc7c86881836f1c09f1149eb78f819c4cf37ac6a637c4193a7f0cd");
    begin("self_test");
    printf(",\"ok\":%s,\"frame_hash\":\"%s\"", ok ? "true" : "false", sha);
    finish();
    return ok ? 0 : 3;
}

int __cdecl sr_observe(DWORD duration_ms, DWORD interval_ms, DWORD target_pid, int self_test) {
    Run r = {0};
    r.filter = target_pid;
    begin("dll_loaded");
    fputs(",\"host\":\"sr_observer.exe\",\"module\":\"sr_probe.dll\",\"scope\":\"observer_only\"", stdout);
    finish();
    if (BCryptOpenAlgorithmProvider(&r.hash, BCRYPT_SHA256_ALGORITHM, NULL, 0)) {
        begin("sha256_unavailable"); finish(); return 3;
    }
    int code;
    if (self_test) code = check(r.hash);
    else if (!duration_ms || duration_ms > 300000 || interval_ms < 16 || interval_ms > 2000) code = 64;
    else {
        ULONGLONG stop = GetTickCount64() + duration_ms;
        do {
            ULONGLONG start = GetTickCount64();
            r.tick++;
            if (!EnumWindows(inspect, (LPARAM)&r)) r.errors++;
            for (unsigned i = 0; i < LIMIT; ++i)
                if (r.targets[i].win && r.targets[i].seen != r.tick) r.targets[i].win = NULL;
            ++r.samples;
            ULONGLONG now = GetTickCount64(), next = start + interval_ms;
            if (now >= stop) break;
            if (next > stop) next = stop;
            if (next > now) Sleep((DWORD)(next-now));
        } while (GetTickCount64() < stop);
        begin("observer_end");
        printf(",\"samples\":%lu,\"matches\":%lu,\"frames\":%lu,\"errors\":%lu",
               r.samples, r.matched, r.frames, r.errors);
        finish();
        code = r.frames ? 0 : r.matched ? 5 : 4;
    }
    BCryptCloseAlgorithmProvider(r.hash, 0);
    return code;
}
