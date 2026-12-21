// Standalone generated x86 Win32 discriminator. No game, input, or external HWND.
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <atomic>
#include <cstdio>

namespace {
constexpr wchar_t cls[] = L"UrgalGeneratedCreatorDispatch";
constexpr UINT_PTR timer = 71;
DWORD ownerPid, uiTid;
HWND target, peer;
HANDLE ready, stop;
std::atomic<HWND> otherCreator{nullptr};
std::atomic<bool> workerReady{false}, installed{false}, cleanup{true};
std::atomic<unsigned> delivered[3]{{0}, {0}, {0}}, selected[3]{{0}, {0}, {0}};
std::atomic<unsigned> sentProc{0}, sentHook{0}, queuedTarget{0}, queuedPeer{0}, wrongHookTid{0};
thread_local HWND duringDispatch = nullptr;
thread_local bool layoutControl = false;

int role(HWND w) {
    if (w == nullptr) return -1;
    if (w == target) return 0;
    if (w == peer) return 1;
    if (w == otherCreator.load()) return 2;
    return -1;
}

bool ownCreator(HWND w, int kind) {
    if (kind < 0) return false;
    DWORD pid = 0;
    const DWORD creator = GetWindowThreadProcessId(w, &pid);
    return pid == ownerPid && creator != 0 && creator == GetCurrentThreadId() &&
           (kind == 2 ? creator != uiTid : creator == uiTid);
}

LRESULT CALLBACK fixtureProc(HWND w, UINT m, WPARAM wp, LPARAM lp) {
    const int kind = role(w);
    if (m == WM_TIMER && wp == timer && lp == 0 && duringDispatch == w && ownCreator(w, kind)) {
        KillTimer(w, timer);
        ++delivered[kind];
        if (kind == 0) ++selected[kind];
        return 0;
    }
    if (m == WM_WINDOWPOSCHANGING && w == target && layoutControl && ownCreator(w, 0))
        ++sentProc;
    return DefWindowProcW(w, m, wp, lp);
}

LRESULT CALLBACK observeOwnCreator(int code, WPARAM wp, LPARAM lp) {
    if (code == HC_ACTION) {
        if (GetCurrentThreadId() != uiTid) {
            ++wrongHookTid; // Do not read a message on another thread.
        } else if (lp != 0) {
            const auto &m = *reinterpret_cast<const CWPSTRUCT *>(lp);
            const int kind = role(m.hwnd);
            // We only examine messages to our generated windows.
            if (m.message == WM_TIMER && m.wParam == timer && m.lParam == 0 &&
                duringDispatch == m.hwnd && ownCreator(m.hwnd, kind)) {
                if (kind == 0) ++queuedTarget;
                if (kind == 1) ++queuedPeer;
            }
            if (m.message == WM_WINDOWPOSCHANGING && m.hwnd == target &&
                layoutControl && duringDispatch == nullptr && ownCreator(m.hwnd, 0))
                ++sentHook;
        }
    }
    return CallNextHookEx(nullptr, code, wp, lp);
}

HWND makeWindow() {
    return CreateWindowExW(0, cls, L"", WS_OVERLAPPED, 10, 10, 32, 32,
                           nullptr, nullptr, GetModuleHandleW(nullptr), nullptr);
}

void pumpKnownWindows() {
    MSG m{};
    for (unsigned i = 0; i < 64 && PeekMessageW(&m, nullptr, 0, 0, PM_REMOVE); ++i) {
        const int kind = role(m.hwnd);
        if (!ownCreator(m.hwnd, kind)) continue;
        if (m.message == WM_TIMER && m.wParam == timer && m.lParam == 0)
            duringDispatch = m.hwnd; // Non-null timer callback is never treated as WndProc.
        DispatchMessageW(&m);
        duringDispatch = nullptr;
    }
}

DWORD WINAPI worker(void *) {
    HWND own = makeWindow();
    otherCreator.store(own);
    DWORD pid = 0;
    const DWORD creator = GetWindowThreadProcessId(target, &pid);
    HHOOK hook = nullptr;
    if (pid == ownerPid && creator == uiTid && creator != 0 && creator != GetCurrentThreadId())
        hook = SetWindowsHookExW(WH_CALLWNDPROC, observeOwnCreator, nullptr, creator);
    installed.store(hook != nullptr);
    workerReady.store(own && SetTimer(own, timer, 25, nullptr) != 0);
    SetEvent(ready);
    const auto start = GetTickCount64();
    while (GetTickCount64() - start < 5000 && WaitForSingleObject(stop, 0) == WAIT_TIMEOUT) {
        pumpKnownWindows();
        Sleep(1);
    }
    if (hook && !UnhookWindowsHookEx(hook)) cleanup.store(false);
    if (own && !DestroyWindow(own)) cleanup.store(false);
    return 0;
}

int report(const char *state, bool ok = false) {
    std::printf("ENTIS_CREATOR_DISPATCH=%s ORIGINAL=NOT_RUN\n", state);
    return ok ? 0 : 2;
}
} // namespace

int main() {
    if (sizeof(void *) != 4) return report("fixture_requires_x86");
    ownerPid = GetCurrentProcessId();
    uiTid = GetCurrentThreadId();
    WNDCLASSEXW info{};
    info.cbSize = static_cast<UINT>(sizeof(info));
    info.hInstance = GetModuleHandleW(nullptr);
    info.lpfnWndProc = fixtureProc;
    info.lpszClassName = cls;
    if (!RegisterClassExW(&info)) return report("fixture_setup_unverified");
    target = makeWindow();
    peer = makeWindow();
    ready = CreateEventW(nullptr, TRUE, FALSE, nullptr);
    stop = CreateEventW(nullptr, TRUE, FALSE, nullptr);
    if (!target || !peer || !ready || !stop) return report("fixture_setup_unverified");
    HANDLE thread = CreateThread(nullptr, 0, worker, nullptr, 0, nullptr);
    if (!thread) return report("fixture_setup_unverified");

    bool exercised = false;
    if (WaitForSingleObject(ready, 2000) == WAIT_OBJECT_0 && workerReady.load()) {
        layoutControl = true; // Direct system layout notification, not DispatchMessage or input.
        const BOOL moved = SetWindowPos(target, nullptr, 20, 20, 0, 0,
                                        SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE | SWP_NOREDRAW);
        layoutControl = false;
        if (moved && SetTimer(target, timer, 25, nullptr) && SetTimer(peer, timer, 25, nullptr)) {
            const auto start = GetTickCount64();
            while (GetTickCount64() - start < 2000) {
                pumpKnownWindows();
                if (delivered[0] && delivered[1] && delivered[2]) break;
                Sleep(1);
            }
            exercised = true;
        }
    }
    SetEvent(stop);
    if (WaitForSingleObject(thread, 2000) != WAIT_OBJECT_0) return report("fixture_cleanup_unverified");
    CloseHandle(thread);
    CloseHandle(ready);
    CloseHandle(stop);
    if (!DestroyWindow(peer) || !DestroyWindow(target) || !cleanup.load())
        return report("fixture_cleanup_unverified");
    if (!exercised || !sentProc || delivered[0] != 1 || delivered[1] != 1 || delivered[2] != 1 ||
        selected[0] != 1 || selected[1] || selected[2] || wrongHookTid)
        return report("fixture_delivery_or_scope_unverified");
    if (!installed.load()) return report("hook_unavailable");
    if (!sentHook) return report("direct_control_unobserved");
    if (queuedTarget == 1 && queuedPeer == 1) return report("queued_hook_observed", true);
    if (!queuedTarget && !queuedPeer) return report("dispatch_only_sent_control_observed", true);
    return report("queued_hook_partial");
}
