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

constexpr bool clears(std::int64_t newer, std::int64_t older) noexcept
{
    return older > 0 && newer > older && newer - older >= 2;
}
static_assert(clears(102, 100) && !clears(101, 100) && !clears(100, 100) && !clears(99, 100));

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

    bool bounds(RECT& frame, POINT& point) const noexcept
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
        return launch.live() && hwnd == GetForegroundWindow() && thread &&
            GetWindowThreadProcessId(hwnd, &pid) == thread && pid == launch.pid &&
            ProcessIdToSessionId(pid, &there) && there &&
            ProcessIdToSessionId(GetCurrentProcessId(), &here) && here == there &&
            IsWindowVisible(hwnd) && !IsIconic(hwnd) && GetAncestor(hwnd, GA_ROOT) == hwnd &&
            (GetWindowLongPtrW(hwnd, GWL_STYLE) & WS_CAPTION) &&
            GetGUIThreadInfo(thread, &gui) && gui.hwndActive == hwnd && gui.hwndFocus == hwnd &&
            !gui.flags && !gui.hwndCapture && read_title() &&
            SUCCEEDED(DwmGetWindowAttribute(hwnd, DWMWA_CLOAKED, &hidden, sizeof(hidden))) && !hidden &&
            SUCCEEDED(DwmGetWindowAttribute(hwnd, DWMWA_EXTENDED_FRAME_BOUNDS, &frame, sizeof(frame))) &&
            GetClientRect(hwnd, &client) && !client.left && !client.top &&
            client.right == 640 && client.bottom == 480 &&
            ClientToScreen(hwnd, &point) && ClientToScreen(hwnd, &end) &&
            end.x - point.x == 640 && end.y - point.y == 480 &&
            point.x >= frame.left && point.y > frame.top && end.x <= frame.right && end.y <= frame.bottom &&
            frame.right - frame.left <= 896 && frame.bottom - frame.top <= 736 &&
            hwnd == GetForegroundWindow();
    }

    bool owned() const noexcept
    {
        RECT frame{};
        POINT point{};
        return bounds(frame, point) && EqualRect(&frame, &visible) && point.x == origin.x && point.y == origin.y;
    }

    bool same_size(winrt::Windows::Graphics::SizeInt32 size) const noexcept
    {
        return size.Width == visible.right - visible.left && size.Height == visible.bottom - visible.top;
    }

    bool start(HWND target)
    {
        if (!target || target != GetForegroundWindow() || !launch.live()) return false;
        old_dpi = SetThreadDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
        if (!old_dpi) return false;
        DWORD pid{};
        hwnd = target;
        thread = GetWindowThreadProcessId(hwnd, &pid);
        wchar_t caption[64]{};
        if (!thread || pid != launch.pid) return false;
        const int n = GetWindowTextW(hwnd, caption, ARRAYSIZE(caption));
        if (n <= 0 || n >= int(ARRAYSIZE(caption) - 1)) return false;
        title = caption;
#ifdef URGAL_WGC_GENERATED
        if (title != L"Urgal generated WGC title") return false;
#endif
        if (!bounds(visible, origin)) return false;
        winrt::check_hresult(RoInitialize(RO_INIT_SINGLETHREADED));
        apartment = true;
        if (!GraphicsCaptureSession::IsSupported()) return false;
        auto interop = winrt::get_activation_factory<GraphicsCaptureItem, IGraphicsCaptureItemInterop>();
        winrt::check_hresult(interop->CreateForWindow(hwnd, winrt::guid_of<IGraphicsCaptureItem>(),
            reinterpret_cast<void**>(winrt::put_abi(item))));
        const auto size = item.Size();
        if (!same_size(size)) return false;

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
        return owned();
    }

    int next(std::int64_t lower, Sample& sample)
    {
        if (!owned()) return -1;
        auto frame = pool.TryGetNextFrame();
        if (!frame) return 0;
        const auto source = frame.SystemRelativeTime().count();
        if (!same_size(frame.ContentSize()) || !frame.Surface() || !clears(source, lower) ||
            !clears(qpc100ns(), source) || !owned()) return -1;
        sample = {std::move(frame), source}; // Lifetime ends with the local consumer, not the session.
        return 1;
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
        if (!launch) return -1;
        auto prior = qpc100ns();
        const auto started = GetTickCount64();
        Session session(*launch);
        if (!prior || !session.start(title)) return -1;
        int count = 0;
        while (GetTickCount64() - started < 1600) {
            Sample frame;
            const auto status = session.next(prior, frame);
            if (status < 0) return -1;
            if (!status) { Sleep(8); continue; }
            prior = frame.source;
            if (++count == 2) break;
        }
        return GetTickCount64() - started < 1600 && count == 2 ? 2 : 0;
    } catch (...) { return -1; }
}

extern "C" __declspec(dllexport) void __cdecl UrgalWgcReleaseTitle(Launch* launch) noexcept { delete launch; }
