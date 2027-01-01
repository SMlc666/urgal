// Scalar readiness on a holder-bound window. No desktop selection, pixel readback, or input.
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#include <bcrypt.h>
#include <d3d11.h>
#include <dwmapi.h>
#include <roapi.h>
#include <windows.graphics.capture.interop.h>
#include <windows.graphics.directx.direct3d11.interop.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Graphics.h>
#include <winrt/Windows.Graphics.Capture.h>
#include <winrt/Windows.Graphics.DirectX.Direct3D11.h>
#include <cstdint>
#ifdef URGAL_WGC_GENERATED
#include <cstdio>
#endif
#include <cstring>
#include <limits>
#include <memory>
#include <string>
#include <utility>

namespace {
using namespace winrt::Windows::Graphics::Capture;
using namespace winrt::Windows::Graphics::DirectX;
using namespace winrt::Windows::Graphics::DirectX::Direct3D11;
using Handle = std::unique_ptr<void, decltype(&CloseHandle)>;
#ifdef URGAL_WGC_GENERATED
#include "generated_title_pin.h"
#else
constexpr unsigned char pin[] = {
    0x2a,0xcc,0x9a,0x82,0xf7,0xb7,0x66,0x91,0x9f,0x64,0x16,0xf6,0x96,0x65,0xbe,0x12,
    0xa4,0x37,0x23,0x28,0x66,0x96,0xc7,0x6f,0xc9,0xcb,0x13,0xbe,0x8b,0x64,0x33,0x7f
}; // Existing verified_game / hy_sr_rhythm.EXE_SHA256.
#endif
static_assert(sizeof(pin) == 32);

// Wire values only: never publish native diagnostics, identities or timing data.
enum class Probe : int {
    pair = 2, sample = 1, no_pair = 0, owner = -1, geometry = -2,
    winrt = -3, capture = -4, frame = -5, source_clock = -6, read_clock = -7,
    internal = -8, read_clock_future = -9, read_clock_clearance = -10
};

constexpr bool clears(std::int64_t newer, std::int64_t older) noexcept
{
    return older > 0 && newer > older && newer - older >= 2;
}
static_assert(clears(102, 100) && !clears(101, 100) && !clears(100, 100) && !clears(99, 100));

// Wait only on ambiguous equality/one-unit clearance for this retained frame.
constexpr Probe qualify_read(std::int64_t source, auto read, auto owned, auto yield)
{
    const auto first = read();
    if (first <= 0) return Probe::read_clock;
    if (first < source) return Probe::read_clock_future;
    if (clears(first, source)) return Probe::sample;
    auto last = first;
    for (int attempt = 0; attempt < 3; ++attempt) {
        const auto guard = owned();
        if (guard != Probe::sample) return guard;
        yield();
        const auto later = read();
        if (later < last) return Probe::read_clock;
        if (later - first >= 40'000) return Probe::read_clock_clearance; // strict 4 ms
        if (clears(later, source)) return Probe::sample;
        last = later;
    }
    return Probe::read_clock_clearance;
}

constexpr Probe read_control(std::int64_t first, std::int64_t subsequent, Probe guard = Probe::sample)
{
    bool started = false;
    return qualify_read(100, [&] { return started ? subsequent : (started = true, first); },
        [&] { return guard; }, [] {});
}
static_assert(read_control(102, 0) == Probe::sample);
static_assert(read_control(100, 102) == Probe::sample);
static_assert(read_control(101, 103) == Probe::sample);
static_assert(read_control(99, 102) == Probe::read_clock_future); // never wait a future frame into validity
static_assert(read_control(0, 102) == Probe::read_clock);
static_assert(read_control(100, 0) == Probe::read_clock);
static_assert(read_control(101, 100) == Probe::read_clock); // clock regressed
static_assert(read_control(100, 101) == Probe::read_clock_clearance);
static_assert(read_control(100, 40'100) == Probe::read_clock_clearance);
static_assert(read_control(100, 102, Probe::owner) == Probe::owner);

#ifdef URGAL_WGC_GENERATED
// Generated-fixture diagnostics only. Never retain absolute clock values in logs.
struct ClockObservation {
    std::int64_t ticks{}, frequency{}, units{};
};

constexpr std::int64_t bounded_delta(std::int64_t left, std::int64_t right) noexcept
{
    constexpr std::int64_t cap = 10'000'000;
    if (left <= 0 || right <= 0) return 0; // Separate validity flag in the receipt.
    const auto delta = left - right;
    return delta > cap ? cap + 1 : delta < -cap ? -cap - 1 : delta;
}
static_assert(bounded_delta(100, 102) == -2 && bounded_delta(102, 100) == 2);
static_assert(bounded_delta(20'000'000, 1) == 10'000'001);
static_assert(bounded_delta(1, 20'000'000) == -10'000'001);
static_assert(bounded_delta(0, 10) == 0);

constexpr bool ordered(ClockObservation left, ClockObservation right) noexcept
{
    return left.units > 0 && right.units > 0 && left.frequency == right.frequency &&
        left.ticks <= right.ticks;
}
static_assert(ordered({10, 10, 1}, {11, 10, 2}));
static_assert(!ordered({11, 10, 2}, {10, 10, 1}));
static_assert(!ordered({10, 10, 1}, {11, 11, 2}));
#endif

std::int64_t qpc100ns(
#ifdef URGAL_WGC_GENERATED
    ClockObservation* observed = nullptr
#endif
) noexcept
{
    LARGE_INTEGER now{}, hz{};
    constexpr std::int64_t scale = 10'000'000, limit = (std::numeric_limits<std::int64_t>::max)() / scale;
    if (!QueryPerformanceCounter(&now) || !QueryPerformanceFrequency(&hz) ||
        now.QuadPart <= 0 || hz.QuadPart <= 0 || hz.QuadPart > limit || now.QuadPart / hz.QuadPart >= limit)
        return 0;
#ifdef URGAL_WGC_GENERATED
    const auto converted = (now.QuadPart / hz.QuadPart) * scale + (now.QuadPart % hz.QuadPart) * scale / hz.QuadPart;
    if (observed) *observed = {now.QuadPart, hz.QuadPart, converted};
    return converted;
#else
    return (now.QuadPart / hz.QuadPart) * scale + (now.QuadPart % hz.QuadPart) * scale / hz.QuadPart;
#endif
}

struct Launch {
    Handle process{nullptr, CloseHandle}, image{nullptr, CloseHandle};
    DWORD pid{};
    FILETIME born{};
    std::wstring path;

    bool checked_process(FILETIME& creation) const noexcept
    {
        FILETIME exit{}, kernel{}, user{};
        wchar_t actual[1024]{};
        DWORD size = ARRAYSIZE(actual);
        return process && GetProcessId(process.get()) == pid &&
            WaitForSingleObject(process.get(), 0) == WAIT_TIMEOUT &&
            GetProcessTimes(process.get(), &creation, &exit, &kernel, &user) &&
            QueryFullProcessImageNameW(process.get(), 0, actual, &size) && size < ARRAYSIZE(actual) &&
            path == actual && WaitForSingleObject(process.get(), 0) == WAIT_TIMEOUT;
    }

    bool live() const noexcept
    {
        FILETIME now{};
        return image && checked_process(now) && CompareFileTime(&now, &born) == 0;
    }

    bool hold(DWORD child, const wchar_t* expected)
    {
        if (!child || child == GetCurrentProcessId() || !expected) return false;
        pid = child;
        path = expected;
        if (path.size() <= 7 || path.size() > 1023 ||
            _wcsicmp(path.c_str() + path.size() - 7, LR"(\SR.exe)")) return false;
        process.reset(OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION | SYNCHRONIZE, FALSE, child));
        if (!checked_process(born) || (!born.dwLowDateTime && !born.dwHighDateTime)) return false;
        auto file = CreateFileW(path.c_str(), GENERIC_READ, FILE_SHARE_READ, nullptr, OPEN_EXISTING,
            FILE_FLAG_SEQUENTIAL_SCAN, nullptr);
        if (file == INVALID_HANDLE_VALUE) return false;
        image.reset(file); // Keep the same read-only file object for the acquired session.
        LARGE_INTEGER size{};
        if (!GetFileSizeEx(file, &size) || size.QuadPart <= 0 || size.QuadPart > 16 * 1024 * 1024)
            return false;
        const auto count = static_cast<DWORD>(size.QuadPart);
        auto bytes = std::make_unique<unsigned char[]>(count);
        unsigned char digest[sizeof(pin)]{};
        DWORD read{};
        return ReadFile(file, bytes.get(), count, &read, nullptr) && read == count &&
            BCryptHash(BCRYPT_SHA256_ALG_HANDLE, nullptr, 0, bytes.get(), count, digest, sizeof(digest)) == 0 &&
            std::memcmp(digest, pin, sizeof(pin)) == 0 && live();
    }
};

struct Sample {
    Direct3D11CaptureFrame frame{nullptr}; // A future in-process consumer may borrow Surface() here.
    std::int64_t source{};
};

struct Session {
    const Launch& launch;
    explicit Session(const Launch& owner) : launch(owner) {}
    HWND hwnd{};
    DWORD thread{};
    std::wstring title;
    RECT visible{};
    POINT origin{};
    DPI_AWARENESS_CONTEXT old_dpi{};
    bool apartment{};
    GraphicsCaptureItem item{nullptr};
    Direct3D11CaptureFramePool pool{nullptr};
    GraphicsCaptureSession capture{nullptr};

    ~Session() noexcept
    {
        try { if (capture) capture.Close(); } catch (...) {}
        try { if (pool) pool.Close(); } catch (...) {}
        capture = nullptr;
        pool = nullptr;
        item = nullptr;
        if (apartment) RoUninitialize();
        if (old_dpi) SetThreadDpiAwarenessContext(old_dpi);
    }

    Probe bounds(RECT& frame, POINT& point) const noexcept
    {
        DWORD pid{}, here{}, there{}, hidden{};
        GUITHREADINFO gui{};
        gui.cbSize = sizeof(gui);
        RECT client{};
        POINT end{640, 480};
        wchar_t caption[64]{};
        const auto read_title = [&] {
            const int n = GetWindowTextW(hwnd, caption, ARRAYSIZE(caption));
            return n > 0 && n < int(ARRAYSIZE(caption) - 1) && title == caption;
        };
        const bool identity = launch.live() && hwnd == GetForegroundWindow() && thread &&
            GetWindowThreadProcessId(hwnd, &pid) == thread && pid == launch.pid &&
            ProcessIdToSessionId(pid, &there) && there &&
            ProcessIdToSessionId(GetCurrentProcessId(), &here) && here == there &&
            IsWindowVisible(hwnd) && !IsIconic(hwnd) && GetAncestor(hwnd, GA_ROOT) == hwnd &&
            (GetWindowLongPtrW(hwnd, GWL_STYLE) & WS_CAPTION) &&
            GetGUIThreadInfo(thread, &gui) && gui.hwndActive == hwnd && gui.hwndFocus == hwnd &&
            !gui.flags && !gui.hwndCapture && read_title() &&
            SUCCEEDED(DwmGetWindowAttribute(hwnd, DWMWA_CLOAKED, &hidden, sizeof(hidden))) && !hidden;
        if (!identity) return Probe::owner;
        const bool physical =
            SUCCEEDED(DwmGetWindowAttribute(hwnd, DWMWA_EXTENDED_FRAME_BOUNDS, &frame, sizeof(frame))) &&
            GetClientRect(hwnd, &client) && !client.left && !client.top &&
            client.right == 640 && client.bottom == 480 &&
            ClientToScreen(hwnd, &point) && ClientToScreen(hwnd, &end) &&
            end.x - point.x == 640 && end.y - point.y == 480 &&
            point.x >= frame.left && point.y > frame.top && end.x <= frame.right && end.y <= frame.bottom &&
            frame.right - frame.left <= 896 && frame.bottom - frame.top <= 736;
        if (!physical) return Probe::geometry;
        return hwnd == GetForegroundWindow() ? Probe::sample : Probe::owner;
    }

    Probe current() const noexcept
    {
        RECT frame{};
        POINT point{};
        const auto binding = bounds(frame, point);
        if (binding != Probe::sample) return binding;
        return EqualRect(&frame, &visible) && point.x == origin.x && point.y == origin.y ?
            Probe::sample : Probe::geometry;
    }

    bool same_size(winrt::Windows::Graphics::SizeInt32 size) const noexcept
    {
        return size.Width == visible.right - visible.left && size.Height == visible.bottom - visible.top;
    }

    Probe start(HWND target)
    {
        if (!target || target != GetForegroundWindow() || !launch.live()) return Probe::owner;
        old_dpi = SetThreadDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
        if (!old_dpi) return Probe::geometry;
        DWORD pid{};
        hwnd = target;
        thread = GetWindowThreadProcessId(hwnd, &pid);
        wchar_t caption[64]{};
        if (!thread || pid != launch.pid) return Probe::owner;
        const int n = GetWindowTextW(hwnd, caption, ARRAYSIZE(caption));
        if (n <= 0 || n >= int(ARRAYSIZE(caption) - 1)) return Probe::owner;
        title = caption;
#ifdef URGAL_WGC_GENERATED
        if (title != L"Urgal generated WGC title") return Probe::owner;
#endif
        const auto binding = bounds(visible, origin);
        if (binding != Probe::sample) return binding;
        if (FAILED(RoInitialize(RO_INIT_SINGLETHREADED))) return Probe::winrt;
        apartment = true;
        try { return open_capture(); } catch (...) { return Probe::capture; }
    }

    Probe open_capture()
    {
        if (!GraphicsCaptureSession::IsSupported()) return Probe::capture;
        auto interop = winrt::get_activation_factory<GraphicsCaptureItem, IGraphicsCaptureItemInterop>();
        winrt::check_hresult(interop->CreateForWindow(hwnd, winrt::guid_of<IGraphicsCaptureItem>(),
            reinterpret_cast<void**>(winrt::put_abi(item))));
        const auto size = item.Size();
        if (!same_size(size)) return Probe::geometry;

        winrt::com_ptr<ID3D11Device> d3d;
        auto create = [&](D3D_DRIVER_TYPE driver) {
            return D3D11CreateDevice(nullptr, driver, nullptr, D3D11_CREATE_DEVICE_BGRA_SUPPORT,
                nullptr, 0, D3D11_SDK_VERSION, d3d.put(), nullptr, nullptr);
        };
        if (FAILED(create(D3D_DRIVER_TYPE_HARDWARE))) {
            d3d = nullptr;
            winrt::check_hresult(create(D3D_DRIVER_TYPE_WARP));
        }
        auto dxgi = d3d.as<IDXGIDevice>();
        winrt::com_ptr<::IInspectable> projected;
        winrt::check_hresult(CreateDirect3D11DeviceFromDXGIDevice(dxgi.get(), projected.put()));
        pool = Direct3D11CaptureFramePool::CreateFreeThreaded(projected.as<IDirect3DDevice>(),
            DirectXPixelFormat::B8G8R8A8UIntNormalized, 2, size);
        capture = pool.CreateCaptureSession(item);
        capture.IsCursorCaptureEnabled(false);
        capture.StartCapture();
        return current();
    }

    Probe next(std::int64_t lower, Sample& sample
#ifdef URGAL_WGC_GENERATED
        , int ordinal, ClockObservation& previous_read
#endif
    )
    {
        const auto before = current();
        if (before != Probe::sample) return before;
        try {
#ifdef URGAL_WGC_GENERATED
            ClockObservation entry{}, returned{};
            qpc100ns(&entry);
#endif
            auto frame = pool.TryGetNextFrame();
            if (!frame) return Probe::no_pair;
#ifdef URGAL_WGC_GENERATED
            qpc100ns(&returned);
#endif
            const auto source = frame.SystemRelativeTime().count();
            if (!same_size(frame.ContentSize()) || !frame.Surface()) return Probe::frame;
            if (!clears(source, lower)) return Probe::source_clock;
#ifdef URGAL_WGC_GENERATED
            // Read at the existing qualifying point. The separate generated
            // entry/return snapshots do not participate in acceptance.
            ClockObservation first{}, last{};
            const auto capture_read = [&] {
                ClockObservation observed{};
                const auto measured = qpc100ns(&observed);
                if (!first.units) first = observed;
                last = observed;
                return measured;
            };
            const auto read = qualify_read(source, capture_read, [&] { return current(); }, [] { Sleep(0); });
            const auto first_read = first.units;
            if (read == Probe::read_clock_future) {
                const auto delta = source - first_read; // Both positive; first_read < source.
                if (delta <= 40'000) {
                    std::fprintf(stderr, "WGC_GENERATED_READ_CLOCK_FUTURE frame=%d ahead_100ns=%lld\n",
                        ordinal, static_cast<long long>(delta));
                } else {
                    std::fprintf(stderr, "WGC_GENERATED_READ_CLOCK_FUTURE frame=%d ahead_100ns=over_40000\n",
                        ordinal);
                }
                // Relative 100ns offsets saturate at +/-10,000,001 (beyond 1s).
                // This distinguishes local raw-QPC reversal/rate change from a
                // monotonic local clock observing an unexpectedly future WGC source.
                // It cannot independently identify the internal compositor clock.
                const unsigned valid = (previous_read.units > 0 ? 1u : 0u) |
                    (entry.units > 0 ? 2u : 0u) | (returned.units > 0 ? 4u : 0u) |
                    (first.units > 0 ? 8u : 0u);
                std::fprintf(stderr,
                    "WGC_GENERATED_CLOCK_ORDER frame=%d valid=%u frequency_hz=%lld "
                    "prev_entry_order=%d entry_return_order=%d return_read_order=%d "
                    "prev_entry_same_hz=%d entry_return_same_hz=%d return_read_same_hz=%d "
                    "source_minus_previous_source=%lld source_minus_previous_read=%lld "
                    "source_minus_entry=%lld source_minus_return=%lld source_minus_read=%lld "
                    "read_minus_previous_read=%lld return_minus_entry=%lld read_minus_return=%lld\n",
                    ordinal, valid, static_cast<long long>(first.frequency),
                    int(ordered(previous_read, entry)), int(ordered(entry, returned)),
                    int(ordered(returned, first)), int(previous_read.frequency == entry.frequency),
                    int(entry.frequency == returned.frequency), int(returned.frequency == first.frequency),
                    static_cast<long long>(bounded_delta(source, lower)),
                    static_cast<long long>(bounded_delta(source, previous_read.units)),
                    static_cast<long long>(bounded_delta(source, entry.units)),
                    static_cast<long long>(bounded_delta(source, returned.units)),
                    static_cast<long long>(bounded_delta(source, first.units)),
                    static_cast<long long>(bounded_delta(first.units, previous_read.units)),
                    static_cast<long long>(bounded_delta(returned.units, entry.units)),
                    static_cast<long long>(bounded_delta(first.units, returned.units)));
            }
#else
            const auto read = qualify_read(source, qpc100ns, [&] { return current(); }, [] { Sleep(0); });
#endif
            if (read != Probe::sample) return read;
            const auto after = current();
            if (after != Probe::sample) return after;
            sample = {std::move(frame), source};
#ifdef URGAL_WGC_GENERATED
            previous_read = last; // Only after all unchanged acceptance checks.
#endif
            return Probe::sample;
        } catch (...) { return Probe::frame; }
    }
};
}

extern "C" __declspec(dllexport) Launch* __cdecl UrgalWgcHoldTitle(DWORD pid, const wchar_t* path) noexcept
{
    try {
        auto held = std::make_unique<Launch>();
        return held->hold(pid, path) ? held.release() : nullptr;
    } catch (...) { return nullptr; }
}

extern "C" __declspec(dllexport) int __cdecl UrgalWgcTitleFrames(const Launch* launch, HWND title) noexcept
{
    try {
        if (!launch) return int(Probe::owner);
#ifdef URGAL_WGC_GENERATED
        ClockObservation previous_read{};
        auto prior = qpc100ns(&previous_read);
#else
        auto prior = qpc100ns();
#endif
        if (!prior) return int(Probe::read_clock);
        const auto started = GetTickCount64();
        Session session(*launch);
        const auto startup = session.start(title);
        if (startup != Probe::sample) return int(startup);
        int count = 0;
        while (GetTickCount64() - started < 1600) {
            Sample frame;
            const auto status = session.next(prior, frame
#ifdef URGAL_WGC_GENERATED
                , count + 1, previous_read
#endif
            );
            if (status == Probe::no_pair) { Sleep(8); continue; }
            if (status != Probe::sample) return int(status);
            prior = frame.source;
            if (++count == 2) break;
        }
        return int(GetTickCount64() - started < 1600 && count == 2 ? Probe::pair : Probe::no_pair);
    } catch (...) { return int(Probe::internal); }
}

extern "C" __declspec(dllexport) void __cdecl UrgalWgcReleaseTitle(Launch* launch) noexcept { delete launch; }
