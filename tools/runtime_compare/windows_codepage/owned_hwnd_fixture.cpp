/* Generated-only Win32 metadata canary. No game, Frida, external HWND or input.
   Build from the MSVC x86 prompt: cl /nologo /W4 /O2 /TP owned_hwnd_fixture.cpp user32.lib psapi.lib */
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <psapi.h>
#include <stdio.h>

enum { OWNER = 1, THREAD, ROOT, OK };
typedef struct { ULONG_PTR instance, registered; ATOM atom; BOOL wide; } Sample;
typedef struct { HWND window; DWORD pid, creator; } ThreadCheck;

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
static BOOL sample(HWND w, DWORD pid, DWORD tid, Sample *out) {
    if (scope(w, pid, tid) != OK) return FALSE;
    out->atom = (ATOM)GetClassLongPtrW(w, GCW_ATOM);
    out->wide = IsWindowUnicode(w);
    out->instance = (ULONG_PTR)(out->wide ? GetWindowLongPtrW(w, GWLP_WNDPROC)
                                         : GetWindowLongPtrA(w, GWLP_WNDPROC));
    out->registered = out->wide ? GetClassLongPtrW(w, GCLP_WNDPROC)
                                : GetClassLongPtrA(w, GCLP_WNDPROC);
    return out->atom && out->instance && out->registered && scope(w, pid, tid) == OK &&
        out->atom == (ATOM)GetClassLongPtrW(w, GCW_ATOM) && out->wide == IsWindowUnicode(w);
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
    DWORD thread_exit;
    HANDLE thread = NULL;
    static ThreadCheck transfer;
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
    transfer.window = top; transfer.pid = pid; transfer.creator = tid;
    thread = CreateThread(NULL, 0, wrong_callback_thread, &transfer, 0, NULL);
    CHECK(thread && WaitForSingleObject(thread, 3000) == WAIT_OBJECT_0 &&
          GetExitCodeThread(thread, &thread_exit) && thread_exit == THREAD);

    CHECK(sample(top, pid, tid, &got) && got.wide && got.instance == (ULONG_PTR)wide_proc &&
          got.registered == got.instance && mapped_executable(got.instance, &image));
    /* The alternate encoding may produce an opaque value. Do not infer
       its shape, look it up, or call it. Check a generated unsupported
       value separately, not a particular Windows implementation outcome. */
    (void)GetWindowLongPtrA(top, GWLP_WNDPROC);
    CHECK((ULONG_PTR)image.lpBaseOfDll > 1u && !mapped_executable((ULONG_PTR)1u, &image));
    CHECK(sample(peer, pid, tid, &other) && other.atom == got.atom &&
          other.instance == got.instance); /* This does not make the HWNDs identical. */
    CHECK(sample(ansi, pid, tid, &other) && !other.wide && other.instance == (ULONG_PTR)ansi_proc &&
          other.registered == other.instance && mapped_executable(other.instance, &image));

    /* Deliberately subclass only our own generated fixture. Never call a
       retrieved procedure (which the API may instead represent as a token). */
    CHECK(SetWindowLongPtrW(top, GWLP_WNDPROC, (LONG_PTR)alternate_proc) == (LONG_PTR)wide_proc);
    CHECK(sample(top, pid, tid, &got) && got.instance == (ULONG_PTR)alternate_proc &&
          got.registered == (ULONG_PTR)wide_proc && mapped_executable(got.instance, &image));
    CHECK(SetWindowLongPtrW(top, GWLP_WNDPROC, (LONG_PTR)wide_proc) == (LONG_PTR)alternate_proc);
    CHECK(sample(top, pid, tid, &got) && got.instance == got.registered);
    dead = peer;
    CHECK(DestroyWindow(peer)); peer = NULL;
    CHECK(scope(dead, pid, tid) == OWNER);
    printf("HWND_CANARY_PASS:%u\n", count);
    rc = 0;
done:
    if (thread) CloseHandle(thread);
    if (popup) DestroyWindow(popup);
    if (child) DestroyWindow(child);
    if (peer) DestroyWindow(peer);
    if (ansi) DestroyWindow(ansi);
    if (top) DestroyWindow(top);
    return rc;
}
