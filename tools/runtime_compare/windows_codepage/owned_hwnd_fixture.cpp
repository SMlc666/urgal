/* Generated-only Win32 metadata canary. No game, Frida, external HWND or input.
   Build from the MSVC x86 prompt: cl /nologo /W4 /O2 /TP owned_hwnd_fixture.cpp user32.lib psapi.lib */
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <psapi.h>
#include <stdio.h>

enum { OWNER = 1, THREAD, ROOT, OK, OTHER_WINDOW, RETIRED, METADATA_UNVERIFIED };
typedef struct { ULONG_PTR instance, registered; ATOM atom; BOOL wide; } Sample;
typedef struct { HWND window; DWORD pid, creator; } ThreadCheck;
struct MetadataCheck {
    HWND target, requested;
    DWORD pid, creator;
    unsigned epoch, requested_epoch;
    ULONG_PTR instance, registered;
    bool wide;
};

static LRESULT CALLBACK wide_proc(HWND w, UINT m, WPARAM a, LPARAM b) {
    return DefWindowProcW(w, m, a, b);
}
static LRESULT CALLBACK ansi_proc(HWND w, UINT m, WPARAM a, LPARAM b) {
    return DefWindowProcA(w, m, a, b);
}
static LRESULT CALLBACK alternate_proc(HWND w, UINT m, WPARAM a, LPARAM b) {
    if (m == WM_APP) return 7; /* Keep the generated body distinct under ICF. */
    return DefWindowProcW(w, m, a, b);
}
static int scope(HWND window, DWORD pid, DWORD creator) {
    DWORD owner = 0, thread = GetWindowThreadProcessId(window, &owner);
    if (!thread || owner != pid) return OWNER;
    if (thread != creator || thread != GetCurrentThreadId()) return THREAD;
    if (GetAncestor(window, GA_ROOT) != window || GetAncestor(window, GA_ROOTOWNER) != window)
        return ROOT;
    return OK;
}
static DWORD WINAPI wrong_callback_thread(void *arg) {
    const auto *test = static_cast<const ThreadCheck *>(arg);
    return (DWORD)scope(test->window, test->pid, test->creator);
}
static BOOL read_metadata(HWND w, Sample *out) {
    out->atom = (ATOM)GetClassLongPtrW(w, GCW_ATOM);
    out->wide = IsWindowUnicode(w);
    out->instance = (ULONG_PTR)(out->wide ? GetWindowLongPtrW(w, GWLP_WNDPROC)
                                         : GetWindowLongPtrA(w, GWLP_WNDPROC));
    out->registered = out->wide ? GetClassLongPtrW(w, GCLP_WNDPROC)
                                : GetClassLongPtrA(w, GCLP_WNDPROC);
    return out->atom && out->instance && out->registered &&
        out->atom == (ATOM)GetClassLongPtrW(w, GCW_ATOM) && out->wide == IsWindowUnicode(w);
}
static BOOL sample(HWND w, DWORD pid, DWORD tid, Sample *out) {
    return scope(w, pid, tid) == OK && read_metadata(w, out) && scope(w, pid, tid) == OK;
}

static DWORD WINAPI read_from_worker(void *arg) {
    const auto &test = *static_cast<const MetadataCheck *>(arg);
    if (GetCurrentThreadId() == test.creator) return THREAD;
    // Only the generated fixture knows its window's lifetime epoch.
    if (test.requested != test.target) return OTHER_WINDOW;
    if (test.requested_epoch != test.epoch) return RETIRED;
    HWND w = test.target;
    const auto same_root = [&] {
        DWORD owner = 0;
        return test.pid == GetCurrentProcessId() &&
            GetWindowThreadProcessId(w, &owner) == test.creator && owner == test.pid &&
            GetAncestor(w, GA_ROOT) == w && GetAncestor(w, GA_ROOTOWNER) == w;
    };
    Sample got{};
    if (!same_root()) return OWNER;
    if (!read_metadata(w, &got) || !same_root()) return METADATA_UNVERIFIED;
    // Compare independently against the generated procedure definitions.
    return got.instance == test.instance && got.registered == test.registered &&
        (got.wide != FALSE) == test.wide ? OK : METADATA_UNVERIFIED;
}

static BOOL run_worker(LPTHREAD_START_ROUTINE worker, void *arg, DWORD expected) {
    HANDLE thread = CreateThread(NULL, 0, worker, arg, 0, NULL);
    if (!thread) return FALSE;
    // The creator waits without recreating or subclassing its windows. If it
    // cannot join, fail only this fixture process; don't unwind the worker's
    // arguments or destroy the queried windows on a thread that is still live.
    if (WaitForSingleObject(thread, 3000) != WAIT_OBJECT_0) {
        fputs("HWND_CANARY_WORKER_UNJOINED\n", stderr);
        ExitProcess(1);
    }
    DWORD result = 0;
    const BOOL read = GetExitCodeThread(thread, &result);
    const BOOL closed = CloseHandle(thread);
    return read && closed && result == expected;
}

static BOOL compare_worker(MetadataCheck test, DWORD expected) {
    return run_worker(read_from_worker, &test, expected);
}
static BOOL mapped_executable(ULONG_PTR value, const MODULEINFO *image) {
    MEMORY_BASIC_INFORMATION region;
    ULONG_PTR base = (ULONG_PTR)image->lpBaseOfDll;
    /* Do not map, inspect or call any value outside our original test image. */
    return value >= base && value - base < image->SizeOfImage &&
        VirtualQuery((LPCVOID)value, &region, sizeof region) == sizeof region &&
        region.AllocationBase == image->lpBaseOfDll && region.Type == MEM_IMAGE &&
        region.State == MEM_COMMIT &&
        (region.Protect == PAGE_EXECUTE_READ || region.Protect == PAGE_EXECUTE);
}
#define CHECK(value) do { if (!(value)) { fprintf(stderr,"HWND_CANARY_FAIL:%u\n", (unsigned)__LINE__); \
                                    goto done; } ++count; } while (0)
int main(void) {
    static const WCHAR wide_name[] = L"UrgalGeneratedWndProcW";
    static const CHAR ansi_name[] = "UrgalGeneratedWndProcA";
    const DWORD pid = GetCurrentProcessId(), tid = GetCurrentThreadId();
    HMODULE self = GetModuleHandleW(NULL);
    WNDCLASSEXW w = {0}; WNDCLASSEXA a = {0};
    HWND top = NULL, peer = NULL, child = NULL, popup = NULL, ansi = NULL, dead;
    MODULEINFO image;
    Sample got, other;
    ThreadCheck transfer{};
    unsigned epoch = 1, retired_epoch;
    int rc = 1;
    unsigned count = 0;

    CHECK(sizeof(void *) == 4); /* Test production IA32 API macros, not x64 alone. */
    CHECK(self && GetModuleInformation(GetCurrentProcess(), self, &image, (DWORD)sizeof image));
    w.cbSize = (UINT)sizeof w; w.hInstance = self; w.lpfnWndProc = wide_proc; w.lpszClassName = wide_name;
    a.cbSize = (UINT)sizeof a; a.hInstance = self; a.lpfnWndProc = ansi_proc; a.lpszClassName = ansi_name;
    CHECK(RegisterClassExW(&w) && RegisterClassExA(&a));
    top = CreateWindowExW(0, wide_name, L"", WS_OVERLAPPED, 0, 0, 32, 32, NULL, NULL, self, NULL);
    peer = CreateWindowExW(0, wide_name, L"", WS_OVERLAPPED, 0, 0, 32, 32, NULL, NULL, self, NULL);
    ansi = CreateWindowExA(0, ansi_name, "", WS_OVERLAPPED, 0, 0, 32, 32, NULL, NULL, self, NULL);
    CHECK(top && peer && ansi && top != peer);
    child = CreateWindowExW(0, wide_name, L"", WS_CHILD, 0, 0, 8, 8, top, NULL, self, NULL);
    popup = CreateWindowExW(0, wide_name, L"", WS_POPUP, 0, 0, 8, 8, top, NULL, self, NULL);
    CHECK(child && popup && scope(child, pid, tid) == ROOT && scope(popup, pid, tid) == ROOT);
    CHECK(scope(top, pid ^ 1u, tid) == OWNER);
    transfer = {top, pid, tid};
    CHECK(run_worker(wrong_callback_thread, &transfer, THREAD));

    CHECK(sample(top, pid, tid, &got) && got.wide && got.instance == (ULONG_PTR)wide_proc &&
          got.registered == got.instance && mapped_executable(got.instance, &image));
    /* The alternate encoding may produce an opaque value. Do not infer
       its shape, look it up, or call it. Check a generated unsupported
       value separately, not a particular Windows implementation outcome. */
    (void)GetWindowLongPtrA(top, GWLP_WNDPROC);
    CHECK((ULONG_PTR)image.lpBaseOfDll > 1u && !mapped_executable((ULONG_PTR)1u, &image));
    CHECK(sample(peer, pid, tid, &other) && other.atom == got.atom &&
          other.instance == got.instance && other.registered == got.registered &&
          other.wide == got.wide); /* This does not make the HWNDs identical. */
    CHECK(sample(ansi, pid, tid, &other) && !other.wide && other.instance == (ULONG_PTR)ansi_proc &&
          other.registered == other.instance && mapped_executable(other.instance, &image));

    CHECK(compare_worker({top, top, pid, tid, epoch, epoch,
                          (ULONG_PTR)wide_proc, (ULONG_PTR)wide_proc, true}, OK));
    CHECK(compare_worker({ansi, ansi, pid, tid, epoch, epoch,
                          (ULONG_PTR)ansi_proc, (ULONG_PTR)ansi_proc, false}, OK));
    CHECK(compare_worker({top, peer, pid, tid, epoch, epoch,
                          (ULONG_PTR)wide_proc, (ULONG_PTR)wide_proc, true}, OTHER_WINDOW));
    CHECK(compare_worker({top, top, pid ^ 1u, tid, epoch, epoch,
                          (ULONG_PTR)wide_proc, (ULONG_PTR)wide_proc, true}, OWNER));

    /* Deliberately subclass only our own generated fixture. Never call a
       retrieved procedure (which the API may instead represent as a token). */
    CHECK(SetWindowLongPtrW(top, GWLP_WNDPROC, (LONG_PTR)alternate_proc) == (LONG_PTR)wide_proc);
    CHECK(sample(top, pid, tid, &got) && got.instance == (ULONG_PTR)alternate_proc &&
          got.registered == (ULONG_PTR)wide_proc && mapped_executable(got.instance, &image));
    CHECK(compare_worker({top, top, pid, tid, epoch, epoch,
                          (ULONG_PTR)alternate_proc, (ULONG_PTR)wide_proc, true}, OK));
    CHECK(SetWindowLongPtrW(top, GWLP_WNDPROC, (LONG_PTR)wide_proc) == (LONG_PTR)alternate_proc);
    CHECK(sample(top, pid, tid, &got) && got.instance == got.registered);
    dead = peer;
    CHECK(DestroyWindow(peer)); peer = NULL;
    CHECK(scope(dead, pid, tid) == OWNER);
    retired_epoch = epoch++;
    peer = CreateWindowExW(0, wide_name, L"", WS_OVERLAPPED, 0, 0, 32, 32, NULL, NULL, self, NULL);
    CHECK(peer && compare_worker({peer, peer, pid, tid, epoch, epoch,
                                  (ULONG_PTR)wide_proc, (ULONG_PTR)wide_proc, true}, OK));
    // Reuse the replacement's HWND in the old request to exercise the
    // recycled-handle case deterministically, regardless of actual reuse.
    CHECK(compare_worker({peer, peer, pid, tid, epoch, retired_epoch,
                          (ULONG_PTR)wide_proc, (ULONG_PTR)wide_proc, true}, RETIRED));
    printf("HWND_CANARY_PASS:%u\n", count);
    rc = 0;
done:
    if (popup) DestroyWindow(popup);
    if (child) DestroyWindow(child);
    if (peer) DestroyWindow(peer);
    if (ansi) DestroyWindow(ansi);
    if (top) DestroyWindow(top);
    return rc;
}
