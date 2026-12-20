// Scalar observations on a holder-bound window. No desktop selection, pixel export, or input.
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
#include <array>
#include <cstdint>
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

std::int64_t qpc100ns() noexcept
{
    LARGE_INTEGER now{}, hz{};
    constexpr std::int64_t scale = 10'000'000, limit = (std::numeric_limits<std::int64_t>::max)() / scale;
    if (!QueryPerformanceCounter(&now) || !QueryPerformanceFrequency(&hz) ||
        now.QuadPart <= 0 || hz.QuadPart <= 0 || hz.QuadPart > limit || now.QuadPart / hz.QuadPart >= limit)
        return 0;
    return (now.QuadPart / hz.QuadPart) * scale + (now.QuadPart % hz.QuadPart) * scale / hz.QuadPart;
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
    Direct3D11CaptureFrame frame{nullptr}; // A fixed in-process consumer borrows Surface() here.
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
    winrt::com_ptr<ID3D11Device> d3d;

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

    Probe next(std::int64_t lower, Sample& sample)
    {
        const auto before = current();
        if (before != Probe::sample) return before;
        try {
            auto frame = pool.TryGetNextFrame();
            if (!frame) return Probe::no_pair;
            const auto source = frame.SystemRelativeTime().count();
            if (!same_size(frame.ContentSize()) || !frame.Surface()) return Probe::frame;
            if (!clears(source, lower)) return Probe::source_clock;
            const auto read = qualify_read(source, qpc100ns, [&] { return current(); }, [] { Sleep(0); });
            if (read != Probe::sample) return read;
            const auto after = current();
            if (after != Probe::sample) return after;
            sample = {std::move(frame), source};
            return Probe::sample;
        } catch (...) { return Probe::frame; }
    }
};

struct Region { UINT x, y, w, h; };
constexpr Region score_roi{97, 360, 38, 20}, staff_roi{190, 345, 118, 82};
constexpr auto stage_w = score_roi.w + staff_roi.w;
constexpr std::int64_t ms = 10'000; // QPC/WGC 100 ns units.
struct CropSample {
    std::int64_t source{}, read{};
    std::array<std::uint32_t, score_roi.w * score_roi.h> score{};
    std::array<std::uint32_t, staff_roi.w * staff_roi.h> staff{};
};

constexpr int side(std::int64_t source, std::int64_t read, std::int64_t arm,
                   std::int64_t lower, std::int64_t upper, std::int64_t end) noexcept
{
    if (!clears(source, arm) || !clears(read, source) || !clears(end, read)) return 0;
    if (clears(lower, read) && lower - source <= 125 * ms) return -1;
    if (clears(source, upper) && read - upper <= 100 * ms) return 1;
    return 0; // Missing, overlap, or too far from the observed transition.
}
static_assert(side(102, 106, 100, 108, 110, 120) == -1);
static_assert(side(112, 116, 100, 108, 110, 120) == 1);
static_assert(side(98, 106, 100, 108, 110, 120) == 0);
static_assert(side(104, 110, 100, 108, 110, 120) == 0);
static_assert(side(110, 116, 100, 108, 110, 120) == 0);
static_assert(side(112, 120, 100, 108, 110, 120) == 0);

struct CropComparison {
    int before{}, after{};
    bool same_score{true}, staff_changed{};
    constexpr void add(int at, bool score_equal, bool staff_equal)
    {
        if (!at) return;
        if (at < 0) ++before;
        else { ++after; staff_changed |= !staff_equal; }
        same_score &= score_equal;
    }
    constexpr int result() const
    {
        return !same_score ? -2 : before < 2 || after < 1 ? 0 : 1 + int(staff_changed);
    }
};
constexpr int crop_control(bool stable, bool moving, bool post = true)
{
    CropComparison proof;
    proof.add(-1, true, true);
    proof.add(-1, true, false); // Motion before the bracket is not after-evidence.
    proof.add(int(post), stable, !moving);
    return proof.result();
}
static_assert(crop_control(true, false) == 1 && crop_control(true, true) == 2);
static_assert(crop_control(false, true) == -2 && crop_control(true, true, false) == 0);

struct Sequence {
    Session session;
    winrt::com_ptr<ID3D11DeviceContext> context;
    winrt::com_ptr<ID3D11Texture2D> staging;
    std::array<CropSample, 64> samples{};
    std::size_t count{};
    std::int64_t prior{}, arm{};
    bool failed{};
    explicit Sequence(const Launch& launch) : session(launch) {}

    bool start(HWND window)
    {
        prior = qpc100ns();
        if (!prior || session.start(window) != Probe::sample) return false;
        session.d3d->GetImmediateContext(context.put());
        D3D11_TEXTURE2D_DESC desc{};
        desc.Width = stage_w; desc.Height = staff_roi.h;
        desc.MipLevels = desc.ArraySize = desc.SampleDesc.Count = 1;
        desc.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
        desc.Usage = D3D11_USAGE_STAGING; desc.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
        return context && SUCCEEDED(session.d3d->CreateTexture2D(&desc, nullptr, staging.put()));
    }

    int poll(std::int64_t mark)
    {
        if (mark < 0 || (arm && arm != mark) || (mark && mark > qpc100ns())) return -1;
        arm = mark;
        Sample sample;
        const auto status = session.next(prior, sample);
        if (status == Probe::no_pair) return 0;
        if (status != Probe::sample) return -1;
        prior = sample.source;
        if (!arm || !clears(sample.source, arm)) return 0;
        if (count == samples.size() || !copy(sample, samples[count]) ||
            (count && !clears(samples[count].read, samples[count-1].read))) return -1;
        ++count;
        return 1;
    }

    bool copy(const Sample& sample, CropSample& row)
    {
        auto access = sample.frame.Surface().as<::Windows::Graphics::DirectX::Direct3D11::IDirect3DDxgiInterfaceAccess>();
        winrt::com_ptr<ID3D11Texture2D> src;
        winrt::check_hresult(access->GetInterface(__uuidof(ID3D11Texture2D), src.put_void()));
        D3D11_TEXTURE2D_DESC desc{}; src->GetDesc(&desc);
        if (desc.Width != UINT(session.visible.right - session.visible.left) ||
            desc.Height != UINT(session.visible.bottom - session.visible.top) ||
            desc.Format != DXGI_FORMAT_B8G8R8A8_UNORM || desc.SampleDesc.Count != 1) return false;
        const auto x = UINT(session.origin.x - session.visible.left);
        const auto y = UINT(session.origin.y - session.visible.top);
        auto copy_roi = [&](Region r, UINT dst) {
            const D3D11_BOX box{x+r.x, y+r.y, 0, x+r.x+r.w, y+r.y+r.h, 1};
            context->CopySubresourceRegion(staging.get(), 0, dst, 0, 0, src.get(), 0, &box);
        };
        copy_roi(score_roi, 0);
        copy_roi(staff_roi, score_roi.w);
        D3D11_MAPPED_SUBRESOURCE map{};
        context->Flush();
        const auto start = qpc100ns();
        if (start <= 0) return false;
        const auto deadline = start + 8 * ms;
        auto hr = context->Map(staging.get(), 0, D3D11_MAP_READ, D3D11_MAP_FLAG_DO_NOT_WAIT, &map);
        while (hr == DXGI_ERROR_WAS_STILL_DRAWING) {
            const auto now = qpc100ns();
            if (now < start || now >= deadline) break;
            Sleep(0);
            hr = context->Map(staging.get(), 0, D3D11_MAP_READ, D3D11_MAP_FLAG_DO_NOT_WAIT, &map);
        }
        if (FAILED(hr)) return false;
        const bool valid = map.pData && map.RowPitch >= stage_w * 4;
        if (valid) {
            auto cpu = static_cast<const std::uint8_t*>(map.pData);
            for (UINT j = 0; j < score_roi.h; ++j)
                std::memcpy(row.score.data() + j*score_roi.w, cpu + j*map.RowPitch, score_roi.w*4);
            for (UINT j = 0; j < staff_roi.h; ++j)
                std::memcpy(row.staff.data() + j*staff_roi.w, cpu + j*map.RowPitch + score_roi.w*4, staff_roi.w*4);
        }
        context->Unmap(staging.get(), 0);
        row.source = sample.source; row.read = qpc100ns();
        const auto nonflat = [](const auto& pixels) {
            for (const auto p : pixels) if ((p ^ pixels[0]) & 0xffffff) return true;
            return false;
        };
        return valid && nonflat(row.score) && nonflat(row.staff) &&
            clears(row.read, row.source) && session.current() == Probe::sample;
    }

    int finish(std::int64_t lower, std::int64_t upper, std::int64_t end) const
    {
        if (failed || !clears(lower, arm) || !clears(upper, lower) || !clears(end, upper) ||
            end - lower > 200 * ms || !clears(qpc100ns(), end) || session.current() != Probe::sample)
            return -1;
        const CropSample* baseline = nullptr;
        CropComparison proof;
        for (std::size_t i = 0; i < count; ++i) {
            const auto& row = samples[i];
            const auto at = side(row.source, row.read, arm, lower, upper, end);
            if (!at) continue;
            if (!baseline) baseline = &row;
            proof.add(at, row.score == baseline->score, row.staff == baseline->staff);
        }
        return proof.result();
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
        auto prior = qpc100ns();
        if (!prior) return int(Probe::read_clock);
        const auto started = GetTickCount64();
        Session session(*launch);
        const auto startup = session.start(title);
        if (startup != Probe::sample) return int(startup);
        int count = 0;
        while (GetTickCount64() - started < 1600) {
            Sample frame;
            const auto status = session.next(prior, frame);
            if (status == Probe::no_pair) { Sleep(8); continue; }
            if (status != Probe::sample) return int(status);
            prior = frame.source;
            if (++count == 2) break;
        }
        return int(GetTickCount64() - started < 1600 && count == 2 ? Probe::pair : Probe::no_pair);
    } catch (...) { return int(Probe::internal); }
}

extern "C" __declspec(dllexport) void __cdecl UrgalWgcReleaseTitle(Launch* launch) noexcept { delete launch; }

extern "C" __declspec(dllexport) Sequence* __cdecl UrgalWgcBeginNatural(const Launch* held, HWND window) noexcept
{
    try {
        if (!held) return nullptr;
        auto run = std::make_unique<Sequence>(*held);
        return run->start(window) ? run.release() : nullptr;
    } catch (...) { return nullptr; }
}

extern "C" __declspec(dllexport) int __cdecl UrgalWgcPollNatural(Sequence* run, std::int64_t mark) noexcept
{
    if (!run || run->failed) return -1;
    try { const auto result = run->poll(mark); if (result >= 0) return result; } catch (...) {}
    run->failed = true;
    return -1;
}

extern "C" __declspec(dllexport) int __cdecl UrgalWgcFinishNatural(
    const Sequence* run, std::int64_t lower, std::int64_t upper, std::int64_t end) noexcept
{
    return run ? run->finish(lower, upper, end) : -1;
}

extern "C" __declspec(dllexport) void __cdecl UrgalWgcEndNatural(Sequence* run) noexcept { delete run; }
