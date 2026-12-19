// Optional generated capture witness for the same process/thread's own test HWND.
// Never capture a monitor and never map a complete frame into CPU memory.
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#include <roapi.h>
#include <d3d11.h>
#include <windows.graphics.capture.interop.h>
#include <windows.graphics.directx.direct3d11.interop.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Graphics.Capture.h>
#include <winrt/Windows.Graphics.DirectX.Direct3D11.h>
#include <cstdint>
#include <memory>

namespace {
using namespace winrt::Windows::Graphics::Capture;
using namespace winrt::Windows::Graphics::DirectX;
using namespace winrt::Windows::Graphics::DirectX::Direct3D11;

constexpr LONG width = 640, height = 480;
constexpr UINT patch = 3, probe_count = 4;
constexpr POINT probes[] = {{64, 64}, {576, 64}, {64, 416}, {576, 416}};
constexpr std::size_t sample_count = probe_count * patch * patch;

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

struct Capture {
    HWND window{};
    bool apartment{};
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
    }

    bool start(HWND target)
    {
        window = target;
        if (!owns_canvas(window)) return false;
        winrt::check_hresult(RoInitialize(RO_INIT_SINGLETHREADED));
        apartment = true;
        if (!GraphicsCaptureSession::IsSupported()) return false;

        auto interop = winrt::get_activation_factory<GraphicsCaptureItem, IGraphicsCaptureItemInterop>();
        winrt::check_hresult(interop->CreateForWindow(window,
            winrt::guid_of<IGraphicsCaptureItem>(), reinterpret_cast<void**>(winrt::put_abi(item))));
        auto size = item.Size();
        if (size.Width != width || size.Height != height) return false;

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
        descriptor.Width = patch * probe_count;
        descriptor.Height = patch;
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
        if (!owns_canvas(window)) return -1;
        auto frame = pool.TryGetNextFrame();
        if (!frame) return 0;
        auto size = frame.ContentSize();
        const auto source = frame.SystemRelativeTime().count();
        if (size.Width != width || size.Height != height || source <= 0) return -1;
        using Access = ::Windows::Graphics::DirectX::Direct3D11::IDirect3DDxgiInterfaceAccess;
        auto access = frame.Surface().as<Access>();
        winrt::com_ptr<ID3D11Texture2D> texture;
        winrt::check_hresult(access->GetInterface(__uuidof(ID3D11Texture2D), texture.put_void()));
        D3D11_TEXTURE2D_DESC descriptor{};
        texture->GetDesc(&descriptor);
        if (descriptor.Width != width || descriptor.Height != height ||
            descriptor.Format != DXGI_FORMAT_B8G8R8A8_UNORM || descriptor.SampleDesc.Count != 1) return -1;

        for (UINT i = 0; i < probe_count; ++i) {
            const auto x = static_cast<UINT>(probes[i].x - 1);
            const auto y = static_cast<UINT>(probes[i].y - 1);
            D3D11_BOX roi{x, y, 0, x + patch, y + patch, 1};
            context->CopySubresourceRegion(staging.get(), 0, i * patch, 0, 0, texture.get(), 0, &roi);
        }
        D3D11_MAPPED_SUBRESOURCE mapping{};
        winrt::check_hresult(context->Map(staging.get(), 0, D3D11_MAP_READ, 0, &mapping));
        auto bytes = static_cast<const std::uint8_t*>(mapping.pData);
        if (!bytes || mapping.RowPitch < patch * probe_count * 4) {
            context->Unmap(staging.get(), 0);
            return -1;
        }
        for (UINT i = 0; i < probe_count; ++i)
            for (UINT y = 0; y < patch; ++y)
                for (UINT x = 0; x < patch; ++x) {
                    const auto p = bytes + y * mapping.RowPitch + (i * patch + x) * 4;
                    colors[(i * patch + y) * patch + x] =
                        (std::uint32_t(p[2]) << 16) | (std::uint32_t(p[1]) << 8) | p[0];
                }
        context->Unmap(staging.get(), 0);
        LARGE_INTEGER completed{};
        if (!QueryPerformanceCounter(&completed) || !owns_canvas(window)) return -1;
        *source100ns = source;
        *readQpc = completed.QuadPart;
        return 1;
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

extern "C" __declspec(dllexport) int __cdecl UrgalWgcRead(
    Capture* capture, std::int64_t* source100ns, std::int64_t* readQpc,
    std::uint32_t* colors, std::size_t count) noexcept
{
    if (!capture || !source100ns || !readQpc || !colors || count != sample_count) return -1;
    try { return capture->read(source100ns, readQpc, colors); }
    catch (...) { return -1; }
}

extern "C" __declspec(dllexport) void __cdecl UrgalWgcClose(Capture* capture) noexcept
{
    delete capture;
}
