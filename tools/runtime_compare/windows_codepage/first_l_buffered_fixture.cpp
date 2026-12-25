// Explicit asset-free Windows test. Only this program's own native window
// and system keyboard device are eligible. Called only by the desktop probe.
#define WIN32_LEAN_AND_MEAN
#define DIRECTINPUT_VERSION 0x0700
#include <windows.h>
#include <dinput.h>
#include <mmsystem.h>
#include <cstdio>
#include <cstdint>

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

int main() {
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

    DIDEVICEOBJECTDATA events[32]{}, edges[2]{};
    DWORD count = 32;
    if (device->GetDeviceData(sizeof(events[0]), events, &count, 0) != DI_OK || count)
        return report("baseline_unverified");
    // Clock samples immediately after the qualifying empty poll. The
    // production observer's pre-empty sanity check uses WinMM; also sample
    // GetTickCount for an independent coarse system-clock comparison.
    const auto predecessor = qpc();
    const DWORD empty_winmm = timeGetTime();
    const DWORD empty_coarse = GetTickCount();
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
    const UINT inserted = SendInput(2, keys, sizeof(INPUT));
    if (inserted == 1) SendInput(1, &keys[1], sizeof(INPUT)); // existing own-down release only
    if (inserted != 2) return report(inserted == 0 ? "submit_zero" :
                                      inserted == 1 ? "submit_partial" : "submission_unverified");
    const auto after = qpc();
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
