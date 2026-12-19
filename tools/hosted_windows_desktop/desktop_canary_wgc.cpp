// Optional generated capture witness for the same process/thread's own test HWND.
// Never capture a monitor and never map a complete frame into CPU memory.
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#include <bcrypt.h>
#include <roapi.h>
#include <d3d11.h>
#include <dwmapi.h>
#include <windows.graphics.capture.interop.h>
#include <windows.graphics.directx.direct3d11.interop.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Graphics.Capture.h>
#include <winrt/Windows.Graphics.DirectX.Direct3D11.h>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <cwchar>
#include <limits>
#include <string>
#include <memory>
#include <optional>

namespace {
namespace urgal_wgc {
struct Box { std::int32_t left, top, right, bottom; }; // Right/bottom exclusive.
struct Point { std::int32_t x, y; };
constexpr std::int32_t client_width = 640, client_height = 480;

// The captioned-window binding has already verified HWND, process, DPI,
// exact 640x480 client size and stable DWM physical geometry. This does not
// acquire a window: it only translates client pixels into that bound frame.
constexpr std::optional<Box> frame_crop(Box visible, Point origin, Box crop) noexcept
{
    using I = std::int64_t;
    const I width = I(visible.right) - visible.left, height = I(visible.bottom) - visible.top;
    const I x = I(origin.x) - visible.left, y = I(origin.y) - visible.top;
    if (x < 0 || y < 0 || x + client_width > width || y + client_height > height ||
        width > client_width + 256 || height > client_height + 256 ||
        crop.left < 0 || crop.top < 0 || crop.left >= crop.right || crop.top >= crop.bottom ||
        crop.right > client_width || crop.bottom > client_height)
        return std::nullopt;
    return Box{std::int32_t(x + crop.left), std::int32_t(y + crop.top),
        std::int32_t(x + crop.right), std::int32_t(y + crop.bottom)};
}

// Fixed SR01 A04 shapes, not a general capture profile. The score contains
// the existing three 12x20 digit tiles. The staff covers LOCAL_X origins
// 190..281, 27x66 artwork and 345 + [0,16] vertical origins. These bounds
// are deliberately insufficient to establish the old full-frame context.
constexpr Box first_l_score{97, 360, 135, 380};
constexpr Box first_l_staff{190, 345, 308, 427};

constexpr std::uint32_t rgb(const std::uint8_t* bgra) noexcept
{
    return (std::uint32_t(bgra[2]) << 16) | (std::uint32_t(bgra[1]) << 8) | bgra[0];
}

// Only the generated fixture expects a flat palette. Readback itself is
// shared two-region geometry, not a decoder for stock pixels.
constexpr bool generated_color(const std::uint8_t* bgra, std::size_t pitch, Box crop,
                               std::uint32_t expected) noexcept
{
    for (auto y = 0; y < crop.bottom - crop.top; ++y)
        for (auto x = 0; x < crop.right - crop.left; ++x)
            if (rgb(bgra + std::size_t(y) * pitch + std::size_t(x) * 4) != expected)
                return false;
    return true;
}

// Deliberately include negative desktop screen positions and a real caption inset.
constexpr Box frame{-62, -82, 600, 438};
constexpr Point client{-55, -51};

constexpr bool maps(Box bounds, Point origin, Box crop, Box expected)
{
    const auto b = frame_crop(bounds, origin, crop);
    return b && b->left == expected.left && b->top == expected.top &&
        b->right == expected.right && b->bottom == expected.bottom;
}

static_assert(maps(frame, client, first_l_score, {104, 391, 142, 411}));
static_assert(maps(frame, client, first_l_staff, {197, 376, 315, 458}));
static_assert(maps(frame, client, {63, 63, 67, 66}, {70, 94, 74, 97})); // existing +1 control column
static_assert(maps({0, 0, 640, 480}, {0, 0}, {575, 415, 578, 418}, {575, 415, 578, 418}));
static_assert(!maps(frame, client, first_l_score, {105, 391, 143, 411}));
static_assert(!frame_crop(frame, {-63, -51}, first_l_score));
static_assert(!frame_crop(frame, {-55, -41}, first_l_score)); // client bottom outside the frame
static_assert(!frame_crop({-300, -300, 600, 438}, client, first_l_staff));
static_assert(!frame_crop(frame, client, {0, 0, 1, 0}));
static_assert(!frame_crop(frame, client, {639, 479, 641, 480}));
static_assert(!frame_crop(frame, client, {-1, 0, 1, 1}));
static_assert(!frame_crop(frame, {std::numeric_limits<std::int32_t>::max(), -51}, first_l_staff));
static_assert(maps(frame, client, {639, 479, 640, 480}, {646, 510, 647, 511}));

constexpr bool generated_region_controls()
{
    constexpr Box sample{97, 360, 100, 362};
    constexpr std::size_t pitch = 20; // three pixels + shifted column + padding
    std::uint8_t colors[2 * pitch]{};
    for (std::size_t row = 0; row < 2; ++row)
        for (std::size_t x = 0; x < 3; ++x) {
            auto p = colors + row * pitch + x * 4;
            p[0] = 0x33; p[1] = 0x22; p[2] = 0x11;
        }
    if (!generated_color(colors, pitch, sample, 0x112233) ||
        generated_color(colors + 4, pitch, sample, 0x112233) ||
        generated_color(colors, pitch, sample, 0x332211)) return false;
    colors[pitch + 8] ^= 1; // a changed far-corner pixel must fail
    return !generated_color(colors, pitch, sample, 0x112233);
}
static_assert(generated_region_controls());
}

using namespace winrt::Windows::Graphics::Capture;
using namespace winrt::Windows::Graphics::DirectX;
using namespace winrt::Windows::Graphics::DirectX::Direct3D11;

constexpr LONG width = urgal_wgc::client_width, height = urgal_wgc::client_height;
constexpr UINT patch = 3, probe_count = 4;
constexpr POINT probes[] = {{64, 64}, {576, 64}, {64, 416}, {576, 416}};
constexpr std::size_t sample_count = probe_count * patch * patch;
using urgal_wgc::Box;
using urgal_wgc::first_l_score;
using urgal_wgc::first_l_staff;
constexpr UINT score_column = (patch + 1) * probe_count;
constexpr UINT staff_column = score_column + (first_l_score.right - first_l_score.left) + 1;
constexpr UINT child_staging_width = staff_column + (first_l_staff.right - first_l_staff.left) + 1;
constexpr UINT child_staging_height = first_l_staff.bottom - first_l_staff.top;
static_assert(child_staging_height >= UINT(first_l_score.bottom - first_l_score.top));

bool owns_canvas(HWND window) noexcept
{
    DWORD process{};
    RECT client{}, outer{};
    return window && GetForegroundWindow() == window && GetFocus() == window &&
        GetWindowThreadProcessId(window, &process) == GetCurrentThreadId() &&
        process == GetCurrentProcessId() && IsWindowVisible(window) && !IsIconic(window) &&
        GetClientRect(window, &client) && client.left == 0 && client.top == 0 &&
        client.right == width && client.bottom == height && GetWindowRect(window, &outer) &&
        outer.right - outer.left == width && outer.bottom - outer.top == height;
}

// Narrow native opener for the fixed stock profile. The held process
// supplies its own image name; no requested path, PID or crop shape is accepted.
bool pinned_sr01_image(HANDLE process)
{
    constexpr unsigned char pin[] = {
        0x2a,0xcc,0x9a,0x82,0xf7,0xb7,0x66,0x91,0x9f,0x64,0x16,0xf6,0x96,0x65,0xbe,0x12,
        0xa4,0x37,0x23,0x28,0x66,0x96,0xc7,0x6f,0xc9,0xcb,0x13,0xbe,0x8b,0x64,0x33,0x7f
    }; // capture_hy_inline.verified_game / native.hy_sr_rhythm.EXE_SHA256
    wchar_t path[1024]{};
    DWORD length = ARRAYSIZE(path);
    if (!process || !QueryFullProcessImageNameW(process, 0, path, &length) ||
        length <= 7 || length >= ARRAYSIZE(path) || _wcsicmp(path + length - 7, LR"(\SR.exe)")) return false;
    auto raw = CreateFileW(path, GENERIC_READ, FILE_SHARE_READ, nullptr, OPEN_EXISTING,
        FILE_FLAG_SEQUENTIAL_SCAN, nullptr);
    if (raw == INVALID_HANDLE_VALUE) return false;
    const std::unique_ptr<void, decltype(&CloseHandle)> file(raw, CloseHandle);
    LARGE_INTEGER size{};
    if (!GetFileSizeEx(file.get(), &size) || size.QuadPart <= 0 || size.QuadPart > 16 * 1024 * 1024)
        return false;
    const auto count = static_cast<DWORD>(size.QuadPart);
    auto image = std::make_unique<unsigned char[]>(count);
    DWORD read{};
    unsigned char digest[sizeof(pin)]{};
    return ReadFile(file.get(), image.get(), count, &read, nullptr) && read == count &&
        BCryptHash(BCRYPT_SHA256_ALG_HANDLE, nullptr, 0, image.get(), count, digest, sizeof(digest)) == 0 &&
        std::memcmp(digest, pin, sizeof(pin)) == 0;
}

struct Capture {
    HWND window{};
    bool apartment{}, stock{};
    DPI_AWARENESS_CONTEXT old_dpi{};
    HANDLE child{};  // Borrowed; the launching verifier retains ownership.
    DWORD gui{};
    std::uint64_t creation{};
    std::wstring title;
    RECT visible{};
    POINT origin{};
    winrt::com_ptr<ID3D11DeviceContext> context;
    winrt::com_ptr<ID3D11Texture2D> staging;
    GraphicsCaptureItem item{nullptr};
    Direct3D11CaptureFramePool pool{nullptr};
    GraphicsCaptureSession session{nullptr};

    ~Capture() noexcept
    {
        try { if (session) session.Close(); } catch (...) {}
        try { if (pool) pool.Close(); } catch (...) {}
        session = nullptr;
        pool = nullptr;
        item = nullptr;
        if (apartment) RoUninitialize();
        if (old_dpi) SetThreadDpiAwarenessContext(old_dpi);
    }

    bool child_bounds(RECT& frame, POINT& client_origin) const noexcept
    {
        DWORD owner{}, here{}, there{}, hidden{};
        FILETIME born{}, exit{}, kernel{}, user{};
        GUITHREADINFO info{};
        info.cbSize = sizeof(info);
        wchar_t actual[64]{};
        RECT client{};
        POINT edge{width, height};
        const auto pid = GetProcessId(child);
        const auto exact_caption = [&] {
            const int n = GetWindowTextW(window, actual, ARRAYSIZE(actual));
            return n > 0 && n < int(ARRAYSIZE(actual) - 1) && title == actual;
        };
        return pid && pid != GetCurrentProcessId() && gui &&
            WaitForSingleObject(child, 0) == WAIT_TIMEOUT &&
            GetProcessTimes(child, &born, &exit, &kernel, &user) &&
            ((std::uint64_t(born.dwHighDateTime) << 32) | born.dwLowDateTime) == creation &&
            ProcessIdToSessionId(pid, &there) && there &&
            ProcessIdToSessionId(GetCurrentProcessId(), &here) && here == there &&
            GetForegroundWindow() == window && GetWindowThreadProcessId(window, &owner) == gui && owner == pid &&
            IsWindowVisible(window) && !IsIconic(window) && GetAncestor(window, GA_ROOT) == window &&
            (GetWindowLongPtrW(window, GWL_STYLE) & WS_CAPTION) &&
            GetGUIThreadInfo(gui, &info) && info.hwndActive == window && info.hwndFocus == window &&
            !info.flags && !info.hwndCapture &&
            exact_caption() &&
            SUCCEEDED(DwmGetWindowAttribute(window, DWMWA_CLOAKED, &hidden, sizeof(hidden))) && !hidden &&
            SUCCEEDED(DwmGetWindowAttribute(window, DWMWA_EXTENDED_FRAME_BOUNDS, &frame, sizeof(frame))) &&
            GetClientRect(window, &client) && !client.left && !client.top &&
            client.right == width && client.bottom == height &&
            ClientToScreen(window, &client_origin) && ClientToScreen(window, &edge) &&
            edge.x - client_origin.x == width && edge.y - client_origin.y == height &&
            client_origin.x >= frame.left && client_origin.y > frame.top && edge.x <= frame.right &&
            edge.y <= frame.bottom && frame.right - frame.left <= width + 256 &&
            frame.bottom - frame.top <= height + 256 && GetForegroundWindow() == window;
    }

    bool owns_target() const noexcept
    {
        if (!child) return owns_canvas(window);
        RECT frame{};
        POINT client{};
        return child_bounds(frame, client) && EqualRect(&frame, &visible) &&
            client.x == origin.x && client.y == origin.y;
    }

    LONG capture_width() const noexcept { return child ? visible.right - visible.left : width; }
    LONG capture_height() const noexcept { return child ? visible.bottom - visible.top : height; }

    bool start_child(HANDLE process, std::uint64_t born, HWND target, DWORD thread,
                     const wchar_t* caption, bool pinned = false)
    {
        constexpr wchar_t prefix[] = L"Urgal WGC child ";
        constexpr auto n = ARRAYSIZE(prefix) - 1;
        if (!process || !born || !target || !caption) return false;
        const auto length = std::wcslen(caption);
        if (pinned ? (!length || length >= 63) :
            (length != n + 32 || std::wcsncmp(caption, prefix, n) ||
             std::wcsspn(caption + n, L"0123456789abcdef") != 32)) return false;
        if (pinned && !(old_dpi = SetThreadDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2)))
            return false;
        stock = pinned;
        child = process;
        creation = born;
        window = target;
        gui = thread;
        title = caption;
        return child_bounds(visible, origin) && (!pinned || pinned_sr01_image(process)) && start(target);
    }

    bool start(HWND target)
    {
        window = target;
        if (!owns_target()) return false;
        winrt::check_hresult(RoInitialize(RO_INIT_SINGLETHREADED));
        apartment = true;
        if (!GraphicsCaptureSession::IsSupported()) return false;

        auto interop = winrt::get_activation_factory<GraphicsCaptureItem, IGraphicsCaptureItemInterop>();
        winrt::check_hresult(interop->CreateForWindow(window,
            winrt::guid_of<IGraphicsCaptureItem>(), reinterpret_cast<void**>(winrt::put_abi(item))));
        auto size = item.Size();
        if (size.Width != capture_width() || size.Height != capture_height()) return false;

        winrt::com_ptr<ID3D11Device> d3d;
        auto flags = D3D11_CREATE_DEVICE_BGRA_SUPPORT;
        auto result = D3D11CreateDevice(nullptr, D3D_DRIVER_TYPE_HARDWARE, nullptr, flags,
            nullptr, 0, D3D11_SDK_VERSION, d3d.put(), nullptr, context.put());
        if (FAILED(result))
        {
            d3d = nullptr;
            context = nullptr;
            winrt::check_hresult(D3D11CreateDevice(nullptr, D3D_DRIVER_TYPE_WARP, nullptr, flags,
                nullptr, 0, D3D11_SDK_VERSION, d3d.put(), nullptr, context.put()));
        }
        auto dxgi = d3d.as<IDXGIDevice>();
        winrt::com_ptr<::IInspectable> projected;
        winrt::check_hresult(CreateDirect3D11DeviceFromDXGIDevice(dxgi.get(), projected.put()));
        auto device = projected.as<IDirect3DDevice>();

        D3D11_TEXTURE2D_DESC descriptor{};
        descriptor.Width = child ? child_staging_width : patch * probe_count;
        descriptor.Height = child ? child_staging_height : patch;
        descriptor.MipLevels = descriptor.ArraySize = descriptor.SampleDesc.Count = 1;
        descriptor.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
        descriptor.Usage = D3D11_USAGE_STAGING;
        descriptor.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
        winrt::check_hresult(d3d->CreateTexture2D(&descriptor, nullptr, staging.put()));

        pool = Direct3D11CaptureFramePool::CreateFreeThreaded(device,
            DirectXPixelFormat::B8G8R8A8UIntNormalized, 2, size);
        session = pool.CreateCaptureSession(item);
        // Use normal WGC policy: do not disable the capture border or request
        // additional access. The fixed probes are well inside the client.
        session.IsCursorCaptureEnabled(false);
        session.StartCapture();
        return true;
    }

    int read(std::int64_t* source100ns, std::int64_t* readQpc, std::uint32_t* colors)
    {
        if (!owns_target()) return -1;
        auto frame = pool.TryGetNextFrame();
        if (!frame) return 0;
        auto size = frame.ContentSize();
        const auto source = frame.SystemRelativeTime().count();
        if (size.Width != capture_width() || size.Height != capture_height() || source <= 0) return -1;
        using Access = ::Windows::Graphics::DirectX::Direct3D11::IDirect3DDxgiInterfaceAccess;
        auto access = frame.Surface().as<Access>();
        winrt::com_ptr<ID3D11Texture2D> texture;
        winrt::check_hresult(access->GetInterface(__uuidof(ID3D11Texture2D), texture.put_void()));
        D3D11_TEXTURE2D_DESC descriptor{};
        texture->GetDesc(&descriptor);
        if (descriptor.Width != static_cast<UINT>(capture_width()) ||
            descriptor.Height != static_cast<UINT>(capture_height()) ||
            descriptor.Format != DXGI_FORMAT_B8G8R8A8_UNORM || descriptor.SampleDesc.Count != 1) return -1;

        const auto physical = child ? Box{visible.left, visible.top, visible.right, visible.bottom} :
            Box{0, 0, width, height};
        const auto anchor = child ? urgal_wgc::Point{origin.x, origin.y} : urgal_wgc::Point{0, 0};
        const UINT stride = patch + (child ? 1u : 0u);
        const UINT stg_width = child ? child_staging_width : stride * probe_count;
        const UINT stg_height = child ? child_staging_height : patch;
        const auto copy_crop = [&](Box crop, UINT column, bool shifted_control) {
            if (shifted_control) ++crop.right; // one extra source column for the +1 control
            const auto b = urgal_wgc::frame_crop(physical, anchor, crop);
            if (!b || column >= stg_width || UINT(b->right - b->left) > stg_width - column ||
                UINT(b->bottom - b->top) > stg_height) return false;
            const D3D11_BOX roi{UINT(b->left), UINT(b->top), 0, UINT(b->right), UINT(b->bottom), 1};
            context->CopySubresourceRegion(staging.get(), 0, column, 0, 0, texture.get(), 0, &roi);
            return true;
        };
        for (UINT i = 0; !stock && i < probe_count; ++i) {
            const LONG x = probes[i].x - 1, y = probes[i].y - 1;
            if (!copy_crop({x, y, x + LONG(patch), y + LONG(patch)}, i * stride, child != nullptr))
                return -1;
        }
        if (child && (!copy_crop(first_l_score, score_column, !stock) ||
                      !copy_crop(first_l_staff, staff_column, !stock))) return -1;
        D3D11_MAPPED_SUBRESOURCE mapping{};
        winrt::check_hresult(context->Map(staging.get(), 0, D3D11_MAP_READ, 0, &mapping));
        auto bytes = static_cast<const std::uint8_t*>(mapping.pData);
        if (!bytes || mapping.RowPitch < stg_width * 4) {
            context->Unmap(staging.get(), 0);
            return -1;
        }
        for (UINT i = 0; !stock && i < probe_count; ++i)
            for (UINT y = 0; y < patch; ++y)
                for (UINT x = 0; x < patch; ++x) {
                    const auto p = bytes + y * mapping.RowPitch + (i * stride + x) * 4;
                    const auto pos = (i * patch + y) * patch + x;
                    colors[pos] = urgal_wgc::rgb(p);
                    if (child) colors[sample_count + pos] = urgal_wgc::rgb(p + 4);
                }
        int status = 1;
        if (stock) {
            // Reject a blank/flat sample. This is not score or note recognition.
            const auto varied = [&](Box shape, UINT column) {
                const auto p = bytes + column * 4;
                return !urgal_wgc::generated_color(p, mapping.RowPitch, shape, urgal_wgc::rgb(p));
            };
            if (varied(first_l_score, score_column)) status |= 2;
            if (varied(first_l_staff, staff_column)) status |= 4;
        } else if (child) {
            // The fixture paints independent score/staff rectangles with the
            // first two known marker colors. No color from these rectangles crosses the ABI.
            const auto matches = [&](Box shape, UINT column, std::uint32_t color) {
                return urgal_wgc::generated_color(bytes + 4 * column, mapping.RowPitch, shape, color);
            };
            const auto score = colors[0], staff = colors[patch * patch];
            if (matches(first_l_score, score_column, score) && matches(first_l_staff, staff_column, staff))
                status |= 2;
            if (!matches(first_l_score, score_column + 1, score) && !matches(first_l_staff, staff_column + 1, staff))
                status |= 4;
        }
        context->Unmap(staging.get(), 0);
        LARGE_INTEGER completed{};
        if (!QueryPerformanceCounter(&completed) || !owns_target()) return -1;
        *source100ns = source;
        *readQpc = completed.QuadPart;
        return status;
    }
};
} // namespace

extern "C" __declspec(dllexport) Capture* __cdecl UrgalWgcOpen(HWND window) noexcept
{
    try {
        auto capture = std::make_unique<Capture>();
        return capture->start(window) ? capture.release() : nullptr;
    } catch (...) { return nullptr; }
}

extern "C" __declspec(dllexport) Capture* __cdecl UrgalWgcOpenChild(
    HANDLE child, std::uint64_t born, HWND target, DWORD thread, const wchar_t* title) noexcept
{
    try {
        auto capture = std::make_unique<Capture>();
        return capture->start_child(child, born, target, thread, title) ? capture.release() : nullptr;
    } catch (...) { return nullptr; }
}

extern "C" __declspec(dllexport) int __cdecl UrgalWgcChildOwned(Capture* capture) noexcept
{
    return capture && capture->child && capture->owns_target();
}

extern "C" __declspec(dllexport) int __cdecl UrgalWgcRead(
    Capture* capture, std::int64_t* source100ns, std::int64_t* readQpc,
    std::uint32_t* colors, std::size_t count) noexcept
{
    if (!capture || capture->stock || !source100ns || !readQpc || !colors ||
        count != sample_count * (capture->child ? 2 : 1)) return -1;
    try { return capture->read(source100ns, readQpc, colors); }
    catch (...) { return -1; }
}

extern "C" __declspec(dllexport) Capture* __cdecl UrgalWgcOpenPinnedSr01(
    HANDLE child, std::uint64_t born, HWND target, DWORD thread, const wchar_t* title) noexcept
{
    try {
        auto capture = std::make_unique<Capture>();
        return capture->start_child(child, born, target, thread, title, true) ? capture.release() : nullptr;
    } catch (...) { return nullptr; }
}

extern "C" __declspec(dllexport) int __cdecl UrgalWgcReadPinnedSr01(
    Capture* capture, std::int64_t* source100ns, std::int64_t* readQpc) noexcept
{
    if (!capture || !capture->stock || !source100ns || !readQpc) return -1;
    try { return capture->read(source100ns, readQpc, nullptr); }
    catch (...) { return -1; }
}

extern "C" __declspec(dllexport) void __cdecl UrgalWgcClose(Capture* capture) noexcept
{
    delete capture;
}
