// Explicit asset-free Windows test. Only this program's own native window
// and system keyboard device are eligible. Called only by the desktop probe.
#define WIN32_LEAN_AND_MEAN
#define DIRECTINPUT_VERSION 0x0700
#include <windows.h>
#include <dinput.h>
#include <mmsystem.h>
#include <cstdio>
#include <cstdint>
#include <cstring>

static_assert(sizeof(void*) == 4 && sizeof(DIDEVICEOBJECTDATA) == 16, "legacy x86 buffer ABI");

namespace {
constexpr wchar_t window_class[] = L"Urg3479GeneratedKeyboardFixture";
constexpr WORD scan = 0x26;
static_assert(scan == DIK_L, "fixed scan-L fixture");

enum class Relative { Earlier, Equal, Later, Unknown };
constexpr Relative relation(std::uint32_t value, std::uint32_t reference) {
    const auto delta = value - reference;
    return !delta ? Relative::Equal : delta < 0x80000000u ? Relative::Later
        : delta > 0x80000000u ? Relative::Earlier : Relative::Unknown;
}
enum class EmptySpan { Within, Before, Beyond, Half, Unobserved };
constexpr EmptySpan empty_span(std::uint32_t value, std::uint32_t empty) {
    const auto delta = value - empty;
    return delta <= 64u ? EmptySpan::Within
        : delta == 0x80000000u ? EmptySpan::Half
        : delta > 0x80000000u ? EmptySpan::Before : EmptySpan::Beyond;
}
constexpr EmptySpan pair_span(std::uint32_t down, std::uint32_t up, std::uint32_t empty) {
    auto first = empty_span(down, empty);
    return first == EmptySpan::Within ? empty_span(up, empty) : first;
}
const char* category(EmptySpan value) {
    switch (value) {
    case EmptySpan::Within: return "within";
    case EmptySpan::Before: return "before_empty";
    case EmptySpan::Beyond: return "beyond_span";
    case EmptySpan::Half: return "half_wrap";
    default: return "unobserved";
    }
}
static_assert(pair_span(1008, 1072, 1008) == EmptySpan::Within);
static_assert(pair_span(1007, 1008, 1008) == EmptySpan::Before);
static_assert(pair_span(1072, 1073, 1008) == EmptySpan::Beyond);
static_assert(pair_span(0xffffffffu, 0, 0xfffffffeu) == EmptySpan::Within);
static_assert(pair_span(63, 64, 0xfffffffeu) == EmptySpan::Beyond);
static_assert(pair_span(0x80000000u, 0x80000001u, 0) == EmptySpan::Half);

// Experimental phase selection only, not an input/score acceptance window.
// Sample early in a coarse tick while WinMM is already observably ahead.
constexpr bool selected_phase(std::uint32_t coarse_before, std::uint32_t winmm,
                              std::uint32_t coarse_after) {
    const auto lead = winmm - coarse_before;
    return coarse_before == coarse_after && lead >= 2u && lead <= 6u;
}
constexpr bool same_coarse_bucket(std::uint32_t empty, std::uint32_t before, std::uint32_t after) {
    return empty == before && before == after;
}
static_assert(selected_phase(1000, 1002, 1000) && selected_phase(1000, 1006, 1000));
static_assert(!selected_phase(1000, 1001, 1000) && !selected_phase(1000, 1007, 1000));
static_assert(!selected_phase(1000, 999, 1000) && !selected_phase(1000, 1002, 1001));
static_assert(selected_phase(0xfffffffeu, 0u, 0xfffffffeu));
static_assert(same_coarse_bucket(42, 42, 42) && !same_coarse_bucket(42, 42, 43));

constexpr bool old_bracket(std::uint64_t lo, std::uint32_t coarse, std::uint64_t hi) {
    return hi >= lo && hi - lo <= 10000 &&
        (coarse == std::uint32_t(lo / 10000) || coarse == std::uint32_t(hi / 10000));
}
static_assert(relation(0, 0xffffffffu) == Relative::Later);
static_assert(relation(10, 10) == Relative::Equal && relation(9, 10) == Relative::Earlier);
static_assert(relation(0x80000000u, 0) == Relative::Unknown);
static_assert(old_bracket(129999, 13, 130001) && !old_bracket(123001, 11, 123005));
static_assert(!old_bracket(123000, 12, 133001) && !old_bracket(123002, 12, 123001));

const char* category(Relative value) {
    switch (value) {
    case Relative::Earlier: return "earlier";
    case Relative::Equal: return "equal";
    case Relative::Later: return "later";
    default: return "unobserved";
    }
}

struct Witness {
    ULONG_PTR marker = 0;
    bool unexpected = false;
    unsigned count = 0;
    DWORD time[2]{};
};

LRESULT CALLBACK fixture_window(HWND window, UINT message, WPARAM key, LPARAM bits) {
    if (message == WM_NCCREATE) {
        const auto create = reinterpret_cast<const CREATESTRUCTW*>(bits);
        SetWindowLongPtrW(window, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(create->lpCreateParams));
    }
    if (message == WM_KEYDOWN || message == WM_KEYUP || message == WM_SYSKEYDOWN || message == WM_SYSKEYUP) {
        auto witness = reinterpret_cast<Witness*>(GetWindowLongPtrW(window, GWLP_USERDATA));
        const bool down = message == WM_KEYDOWN;
        if (witness) {
            if (!witness->marker || ULONG_PTR(GetMessageExtraInfo()) != witness->marker || key != 'L' ||
                ((std::uint32_t(bits) >> 16) & 0xffu) != scan || (std::uint32_t(bits) & 0x01000000u) ||
                witness->count >= 2 || message != (witness->count ? WM_KEYUP : WM_KEYDOWN) ||
                ((std::uint32_t(bits) >> 30) != (down ? 0u : 3u)) ||
                GetForegroundWindow() != window || GetFocus() != window)
                witness->unexpected = true;
            else
                witness->time[witness->count++] = DWORD(GetMessageTime());
        }
    }
    return DefWindowProcW(window, message, key, bits);
}

bool interactive() {
    DWORD session = 0, length = 0;
    USEROBJECTFLAGS flags{};
    if (!ProcessIdToSessionId(GetCurrentProcessId(), &session) || session == 0 ||
        !GetUserObjectInformationW(GetProcessWindowStation(), UOI_FLAGS, &flags, sizeof(flags), &length) ||
        !(flags.dwFlags & WSF_VISIBLE))
        return false;
    auto input = OpenInputDesktop(0, FALSE, DESKTOP_READOBJECTS);
    if (!input) return false;
    wchar_t a[128]{}, b[128]{};
    const bool match = GetUserObjectInformationW(input, UOI_NAME, a, sizeof(a), &length) &&
        GetUserObjectInformationW(GetThreadDesktop(GetCurrentThreadId()), UOI_NAME, b, sizeof(b), &length) &&
        *a && lstrcmpW(a, b) == 0;
    CloseDesktop(input);
    return match;
}

bool owned(HWND window, bool pre) {
    DWORD pid = 0;
    GUITHREADINFO gui{};
    gui.cbSize = sizeof(gui);
    if (GetForegroundWindow() != window || !IsWindowVisible(window) || IsIconic(window) ||
        GetWindowThreadProcessId(window, &pid) != GetCurrentThreadId() || pid != GetCurrentProcessId() ||
        !GetGUIThreadInfo(GetCurrentThreadId(), &gui) || gui.hwndActive != window || gui.hwndFocus != window ||
        gui.flags || gui.hwndCapture || gui.hwndMenuOwner || gui.hwndMoveSize)
        return false;
    if (pre) {
        constexpr int modifier_or_l[] = {'L', VK_SHIFT, VK_CONTROL, VK_MENU, VK_LWIN, VK_RWIN};
        for (int key : modifier_or_l)
            if (GetAsyncKeyState(key) & 0x8000) return false;
        if (MapVirtualKeyExW(scan, MAPVK_VSC_TO_VK_EX, GetKeyboardLayout(0)) != 'L') return false;
    }
    return true;
}

void pump_owned(HWND window) {
    MSG msg{};
    for (unsigned i = 0; i < 64 && PeekMessageW(&msg, window, 0, 0, PM_REMOVE); ++i)
        DispatchMessageW(&msg);
}

LONGLONG qpc() {
    LARGE_INTEGER value{};
    return QueryPerformanceCounter(&value) ? value.QuadPart : 0;
}

struct TimerPeriod {
    bool active = false;
    TimerPeriod() = default;
    TimerPeriod(const TimerPeriod&) = delete;
    TimerPeriod& operator=(const TimerPeriod&) = delete;
    bool request() {
        active = timeBeginPeriod(1) == TIMERR_NOERROR;
        return active;
    }
    bool restore() {
        if (!active) return true;
        active = false; // Pair this request exactly once, including refusal paths.
        return timeEndPeriod(1) == TIMERR_NOERROR;
    }
    ~TimerPeriod() { restore(); }
};

struct OwnedFixture {
    HWND window = nullptr;
    HMODULE input = nullptr, realtime = nullptr;
    LPDIRECTINPUTA di = nullptr;
    LPDIRECTINPUTDEVICEA device = nullptr;
    ~OwnedFixture() {
        if (device) { device->Unacquire(); device->Release(); }
        if (di) di->Release();
        if (input) FreeLibrary(input);
        if (realtime) FreeLibrary(realtime);
        if (window) DestroyWindow(window);
    }
};

int report(const char* result, bool proved = false, bool bracket = false,
           Relative precise = Relative::Unknown, Relative legacy = Relative::Unknown,
           const char* message_ticks = "unobserved", EmptySpan empty_winmm = EmptySpan::Unobserved,
           EmptySpan empty_coarse = EmptySpan::Unobserved) {
    std::printf("result=%s old_clock=%s di_vs_precise=%s di_vs_winmm=%s di_win32_time=%s"
                " empty_winmm_span=%s empty_tickcount_span=%s\n",
        result, proved ? (bracket ? "within" : "refused") : "unobserved",
        category(precise), category(legacy), message_ticks, category(empty_winmm), category(empty_coarse));
    return proved ? 0 : 2;
}
} // namespace

int main(int argc, char** argv) {
    const bool highres = argc == 2 && std::strcmp(argv[1], "--highres-phase") == 0;
    if (argc != 1 && !highres) return report("argument_refused");
    if (!interactive()) return report("not_interactive");
    LARGE_INTEGER frequency{};
    if (!QueryPerformanceFrequency(&frequency) || frequency.QuadPart < 1000) return report("clock_unavailable");
    const auto limit = frequency.QuadPart / 2; // 500 ms, no late or repeated action.
    Witness witness{};
    OwnedFixture fixture{};
    const HINSTANCE instance = GetModuleHandleW(nullptr);
    WNDCLASSW wc{};
    wc.hInstance = instance;
    wc.lpfnWndProc = fixture_window;
    wc.lpszClassName = window_class;
    if (!RegisterClassW(&wc)) return report("owner_unavailable");
    auto& window = fixture.window;
    window = CreateWindowExW(0, window_class, L"Generated DirectInput fixture", WS_OVERLAPPEDWINDOW,
        CW_USEDEFAULT, CW_USEDEFAULT, 256, 192, nullptr, nullptr, instance, &witness);
    if (!window) return report("owner_unavailable");
    ShowWindow(window, SW_SHOWNORMAL);
    const auto start = qpc();
    for (auto now = start; start > 0 && now >= start && now - start <= limit; now = qpc()) {
        pump_owned(window);
        if (owned(window, true)) break;
        Sleep(1);
    }
    if (!owned(window, true) || witness.unexpected) return report("owner_unavailable");

    fixture.input = LoadLibraryExW(L"dinput.dll", nullptr, LOAD_LIBRARY_SEARCH_SYSTEM32);
    const auto create = fixture.input
        ? reinterpret_cast<decltype(&DirectInputCreateA)>(GetProcAddress(fixture.input, "DirectInputCreateA")) : nullptr;
    DIPROPDWORD buffer{{sizeof(DIPROPDWORD), sizeof(DIPROPHEADER), 0, DIPH_DEVICE}, 32};
    auto& device = fixture.device;
    if (!create || create(instance, DIRECTINPUT_VERSION, &fixture.di, nullptr) != DI_OK || !fixture.di ||
        fixture.di->CreateDevice(GUID_SysKeyboard, &device, nullptr) != DI_OK || !device ||
        device->SetCooperativeLevel(window, DISCL_FOREGROUND | DISCL_NONEXCLUSIVE) != DI_OK ||
        device->SetDataFormat(&c_dfDIKeyboard) != DI_OK ||
        device->SetProperty(DIPROP_BUFFERSIZE, &buffer.diph) != DI_OK || device->Acquire() != DI_OK)
        return report("device_unavailable");
    fixture.realtime = LoadLibraryExW(L"api-ms-win-core-realtime-l1-1-1.dll", nullptr, LOAD_LIBRARY_SEARCH_SYSTEM32);
    using Precise = void (WINAPI*)(PULONGLONG);
    const auto precise = fixture.realtime
        ? reinterpret_cast<Precise>(GetProcAddress(fixture.realtime, "QueryInterruptTimePrecise")) : nullptr;
    if (!precise) return report("clock_unavailable");

    TimerPeriod timer;
    if (highres && !timer.request()) return report("timer_resolution_unavailable");
    const auto phase_unavailable = [&]() {
        return report(timer.restore() ? "phase_unavailable" : "timer_restore_unverified");
    };

    DIDEVICEOBJECTDATA events[32]{}, edges[2]{};
    DWORD count = 32, empty_winmm = 0, empty_coarse = 0, empty_coarse_before = 0;
    LONGLONG predecessor = 0;
    const auto empty_poll = [&]() {
        count = 32;
        if (device->GetDeviceData(sizeof(events[0]), events, &count, 0) != DI_OK || count)
            return false;
        // Clock samples immediately after this actual empty poll, as in
        // the production observer. The default mode keeps its original order.
        predecessor = qpc();
        if (highres) empty_coarse_before = GetTickCount();
        empty_winmm = timeGetTime();
        empty_coarse = GetTickCount();
        return true;
    };
    if (highres) {
        // No injected input while seeking the clock phase. Requalify the
        // owner and empty device immediately in the selected coarse bucket.
        bool qualified = false;
        const auto started = qpc();
        for (auto now = started; started > 0 && now >= started && now - started <= limit; now = qpc()) {
            pump_owned(window);
            if (!owned(window, true) || witness.unexpected) return report("owner_unavailable");
            const DWORD coarse = GetTickCount(), winmm = timeGetTime(), coarse_after = GetTickCount();
            if (selected_phase(coarse, winmm, coarse_after)) {
                if (!empty_poll()) return report("baseline_unverified");
                if (coarse == empty_coarse && selected_phase(empty_coarse_before, empty_winmm, empty_coarse)) {
                    qualified = true;
                    break;
                }
            }
            Sleep(1);
        }
        if (!qualified) return phase_unavailable();
    } else if (!empty_poll()) {
        return report("baseline_unverified");
    }
    witness.marker = (ULONG_PTR(predecessor) ^ ULONG_PTR(window)) | 1u;
    INPUT keys[2]{};
    for (unsigned i = 0; i < 2; ++i) {
        keys[i].type = INPUT_KEYBOARD;
        keys[i].ki.wScan = scan;
        keys[i].ki.dwFlags = KEYEVENTF_SCANCODE | (i ? KEYEVENTF_KEYUP : 0);
        keys[i].ki.dwExtraInfo = witness.marker;  // Window witness only; time remains OS-generated.
    }
    if (!owned(window, true) || witness.unexpected || predecessor <= 0) return report("pre_submit_refused");
    ULONGLONG lo = 0, hi = 0;
    precise(&lo);
    const DWORD legacy = timeGetTime();
    precise(&hi);
    const auto before = qpc();
    if (!lo || hi < lo) return report("clock_unavailable");
    if (before < predecessor || before - predecessor > frequency.QuadPart / 125 ||
        GetForegroundWindow() != window) return report("pre_submit_refused"); // 8 ms
    const DWORD submit_coarse = highres ? GetTickCount() : 0;
    if (highres && submit_coarse != empty_coarse) return phase_unavailable();
    const UINT inserted = SendInput(2, keys, sizeof(INPUT));
    if (inserted == 1) SendInput(1, &keys[1], sizeof(INPUT)); // existing own-down release only
    if (inserted != 2) return report(inserted == 0 ? "submit_zero" :
                                      inserted == 1 ? "submit_partial" : "submission_unverified");
    const auto after = qpc();
    const DWORD returned_coarse = highres ? GetTickCount() : 0;
    if (after < before || after - before > frequency.QuadPart / 125) return report("submission_unverified");

    unsigned seen = 0;
    bool closed = false;
    for (auto now = after; now >= after && now - before <= limit; now = qpc()) {
        pump_owned(window);
        if (!owned(window, false) || witness.unexpected) return report("ownership_or_message_refused");
        count = 32;
        if (device->GetDeviceData(sizeof(events[0]), events, &count, 0) != DI_OK || count > 32)
            return report("poll_refused");
        const auto polled = qpc();
        if (polled < now || polled - before > limit) return report("receipt_unobserved");
        for (DWORD i = 0; i < count; ++i) {
            const auto& edge = events[i];
            if (seen >= 2 || edge.dwOfs != scan || bool(edge.dwData & 0x80) != (seen == 0) ||
                (seen && (relation(edge.dwSequence, edges[0].dwSequence) != Relative::Later ||
                          relation(edge.dwTimeStamp, edges[0].dwTimeStamp) == Relative::Earlier ||
                          relation(edge.dwTimeStamp, edges[0].dwTimeStamp) == Relative::Unknown)))
                return report("buffer_order_refused");
            edges[seen++] = edge;
        }
        closed = seen == 2 && count == 0;
        if (closed && witness.count == 2) {
            if (!owned(window, false)) return report("ownership_or_message_refused");
            const auto observed = edges[0].dwTimeStamp;
            if (highres) {
                if (!timer.restore()) return report("timer_restore_unverified");
                // These are measured relations only, and emitted only after
                // the fresh marked window and ordered DI pair both close.
                std::printf("phase=highres_requested coarse_bucket=%s di_empty_coarse=%s\n",
                    same_coarse_bucket(empty_coarse, submit_coarse, returned_coarse) ? "stable" : "changed",
                    observed == empty_coarse && edges[1].dwTimeStamp == empty_coarse ? "both_equal" : "not_both_equal");
            }
            return report("both_observed", true, old_bracket(lo, legacy, hi),
                relation(observed, DWORD(hi / 10000)), relation(observed, legacy),
                observed == witness.time[0] && edges[1].dwTimeStamp == witness.time[1] ? "equal" : "different",
                pair_span(observed, edges[1].dwTimeStamp, empty_winmm),
                pair_span(observed, edges[1].dwTimeStamp, empty_coarse));
        }
        Sleep(1);
    }
    if (closed) return report("directinput_pair_only");
    return report(witness.count == 2 ? "win32_pair_only" : "receipt_unobserved");
}
