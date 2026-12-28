// Asset-free test of the actual production host-owned resource descriptor API.
#include "core_host_state.hpp"
#include "urgal_local_vfs_path.hpp"

#include <atomic>
#include <cassert>
#include <chrono>
#include <fstream>
#include <string>
#include <thread>
#if defined(_WIN32)
# include <windows.h>
#else
# include <fcntl.h>
# include <unistd.h>
#endif

namespace {
using urgal::gdext::UrgalCoreHostInstance;
using urgal::gdext::core_host::init_host_tables;
using urgal::local_vfs::to_utf8;
namespace fs = std::filesystem;

struct Scratch {
    fs::path root;
    Scratch() {
        const auto stamp = std::chrono::steady_clock::now().time_since_epoch().count();
        root = fs::temp_directory_path() / ("urgal-owned-read-" + std::to_string(stamp));
        assert(fs::create_directory(root));
        root = fs::canonical(root);
    }
    ~Scratch() {
        std::error_code ignored;
        fs::remove_all(root, ignored);
    }
};

void write(const fs::path& path, std::string_view bytes) {
    fs::create_directories(path.parent_path());
    std::ofstream file(path, std::ios::binary);
    assert(file);
    file.write(bytes.data(), static_cast<std::streamsize>(bytes.size()));
    assert(file);
}

struct Descriptor {
    UrgalVfsOwnedReadV1 view{
        static_cast<uint32_t>(sizeof(UrgalVfsOwnedReadV1)), URGAL_VFS_NATIVE_HANDLE_NONE, 0, 0};
    Descriptor() = default;
    Descriptor(const Descriptor&) = delete;
    Descriptor& operator=(const Descriptor&) = delete;
    ~Descriptor() { close(); }

    void close() {
        if (view.handle_kind == URGAL_VFS_NATIVE_HANDLE_NONE) return;
#if defined(_WIN32)
        assert(view.handle_kind == URGAL_VFS_NATIVE_HANDLE_WIN32);
        assert(CloseHandle(reinterpret_cast<HANDLE>(view.native_handle)));
#else
        assert(view.handle_kind == URGAL_VFS_NATIVE_HANDLE_POSIX_FD);
        assert(::close(static_cast<int>(view.native_handle)) == 0);
#endif
        view.handle_kind = URGAL_VFS_NATIVE_HANDLE_NONE;
    }

    std::string read() const {
        // Every fixture contains only a few authored bytes.
        assert(view.size_bytes <= 64);
        std::string result(static_cast<size_t>(view.size_bytes), '\0');
#if defined(_WIN32)
        DWORD bytes = 0;
        assert(ReadFile(reinterpret_cast<HANDLE>(view.native_handle), result.data(),
                        static_cast<DWORD>(result.size()), &bytes, nullptr));
        assert(bytes == result.size());
#else
        const auto result_count = ::read(static_cast<int>(view.native_handle), result.data(), result.size());
        assert(result_count >= 0 && static_cast<size_t>(result_count) == result.size());
#endif
        return result;
    }

    bool is_closed() const {
#if defined(_WIN32)
        DWORD flags = 0;
        return !GetHandleInformation(reinterpret_cast<HANDLE>(view.native_handle), &flags)
            && GetLastError() == ERROR_INVALID_HANDLE;
#else
        return ::fcntl(static_cast<int>(view.native_handle), F_GETFD) < 0 && errno == EBADF;
#endif
    }
};

class UnsupportedProvider final : public urgal::gdext::core_host::VfsReadProvider {
public:
    int calls = 0;
    int32_t stat(const std::string&, UrgalVfsStat&) override { ++calls; return -ENOENT; }
    int32_t read_dir(const std::string&, urgal::gdext::core_host::VfsEntries&) override {
        ++calls; return -ENOENT;
    }
    int32_t open(const std::string&, urgal::Reader::Ptr&) override {
        ++calls; return -ENOENT;
    }
};

int32_t acquire(UrgalCoreHostInstance& host, const char* path, Descriptor& output) {
    return host.vfs.open_owned_read(host.vfs.base.ctx, path, &output.view);
}

void test_lifecycle_and_policy(const fs::path& root) {
    const auto base = root / "base";
    const auto overlay = root / "overlay";
    const auto second = root / "other";
    const auto saved = root / "save";
    write(base / "asset", "original");
    write(overlay / "asset", "patch");
    write(base / "plain", "plain");
    write(second / "asset", "new-owner");
    write(saved / "slot", "save");
    Descriptor first;
    Descriptor other;
    {
        UrgalCoreHostInstance host;
        host.game_dir = to_utf8(base);
        host.overlay_dir = to_utf8(overlay);
        host.save_dir = to_utf8(saved);
        init_host_tables(&host);
        // The original V1 ABI still works through the advertised longer table.
        const auto& old = host.vfs.base;
        assert(urgal_vfs_validate_v1(&old));
        assert(old.struct_size == sizeof(UrgalVfsOwnedReadApiV1));
        const auto* extension = &host.vfs;
        assert(extension->owned_read_version == URGAL_VFS_OWNED_READ_VERSION_1);
        UrgalVfsFileHandle legacy{};
        assert(old.open_read(old.ctx, "asset", &legacy) == 0);
        uint8_t bytes[5]{};
        assert(old.file_read(old.ctx, legacy, bytes, sizeof(bytes)) == 5);
        assert(std::string(reinterpret_cast<char*>(bytes), sizeof(bytes)) == "patch");
        old.file_close(old.ctx, legacy);
        assert(host.open_files.empty());

        assert(acquire(host, "asset", first) == 0);
        assert(first.view.size_bytes == 5);
        assert(host.open_files.empty()); // not an owner session token
        Descriptor fallback;
        assert(acquire(host, "plain", fallback) == 0);
        assert(fallback.read() == "plain");
        Descriptor denied;
        assert(acquire(host, "@save/slot", denied) < 0);
        assert(acquire(host, "../other/asset", denied) < 0);
        assert(acquire(host, "/other/asset", denied) < 0);
        assert(acquire(host, "asset/child", denied) < 0);
        assert(acquire(host, "missing", denied) < 0);
        assert(denied.view.handle_kind == URGAL_VFS_NATIVE_HANDLE_NONE);
        UrgalVfsOwnedReadV1 short_view{8, 99, 17, 42};
        assert(extension->open_owned_read(old.ctx, "asset", &short_view) < 0);
        assert(short_view.handle_kind == 99 && short_view.native_handle == 42);
        std::thread foreign([&] {
            Descriptor refused;
            assert(acquire(host, "asset", refused) == -EPERM);
            assert(refused.view.handle_kind == URGAL_VFS_NATIVE_HANDLE_NONE);
        });
        foreign.join();

        host.read_provider = std::make_unique<UnsupportedProvider>();
        auto* provider = static_cast<UnsupportedProvider*>(host.read_provider.get());
        assert(acquire(host, "asset", denied) == URGAL_VFS_OWNED_READ_UNSUPPORTED);
        assert(provider->calls == 0);
        host.reset_vfs_session();
        host.game_dir = to_utf8(second);
        host.overlay_dir.clear();
        assert(acquire(host, "asset", other) == 0);
    }
    // Both descriptors remain valid after the game host was rebound/destroyed.
    std::thread a([&] { assert(first.read() == "patch"); first.close(); assert(first.is_closed()); });
    std::thread b([&] { assert(other.read() == "new-owner"); other.close(); assert(other.is_closed()); });
    a.join();
    b.join();
}

void test_symlinks_and_replacement(const fs::path& root) {
    const auto base = root / "link-base";
    const auto overlay = root / "link-overlay";
    const auto outside = root / "outside";
    write(base / "asset", "allowed");
    write(base / "dir" / "file", "allowed");
    write(outside / "asset", "outside");
    write(outside / "file", "outside");
    fs::create_directory(overlay);
    std::error_code ec;
    fs::create_symlink(outside / "asset", overlay / "asset", ec);
    if (ec) {
#if defined(_WIN32)
        // Windows configurations without link authority still exercise all
        // other native lifetime/lookup cases. Record rather than hide it.
        std::printf("OWNED_READ_SYMLINK_SETUP_UNAVAILABLE=%d\n", ec.value());
        return;
#else
        assert(!ec);
#endif
    }
    fs::create_directory_symlink(outside, base / "linked", ec);
    assert(!ec);
    UrgalCoreHostInstance host;
    host.game_dir = to_utf8(base);
    host.overlay_dir = to_utf8(overlay);
    init_host_tables(&host);
    Descriptor denied;
    // An invalid overlay is an error, not permission to use the base.
    assert(acquire(host, "asset", denied) < 0);
    assert(denied.view.handle_kind == URGAL_VFS_NATIVE_HANDLE_NONE);
    host.overlay_dir.clear();
    assert(acquire(host, "linked/file", denied) < 0);
    Descriptor retained;
    assert(acquire(host, "dir/file", retained) == 0);
#if !defined(_WIN32)
    // Swap the actual directory after opening; the held native descriptor
    // remains bound to its authorized original file.
    fs::rename(base / "dir", base / "parked");
    fs::create_directory_symlink(outside, base / "dir");
    assert(acquire(host, "dir/file", denied) < 0);
    assert(retained.read() == "allowed");
    fs::remove(base / "dir");
    fs::rename(base / "parked", base / "dir");

    // Concurrently substitute the same child with an external symlink. A
    // successful owner open must always return the real authorized bytes.
    std::atomic<bool> start{false};
    std::thread swapper([&] {
        while (!start.load(std::memory_order_acquire)) std::this_thread::yield();
        for (int i = 0; i < 200; ++i) {
            fs::rename(base / "dir", base / "parked");
            fs::create_directory_symlink(outside, base / "dir");
            std::this_thread::yield();
            fs::remove(base / "dir");
            fs::rename(base / "parked", base / "dir");
            std::this_thread::yield();
        }
    });
    start.store(true, std::memory_order_release);
    unsigned admitted = 0, rejected = 0;
    for (int i = 0; i < 800; ++i) {
        Descriptor probe;
        if (acquire(host, "dir/file", probe) == 0) {
            assert(probe.read() == "allowed");
            ++admitted;
        } else {
            assert(probe.view.handle_kind == URGAL_VFS_NATIVE_HANDLE_NONE);
            ++rejected;
        }
    }
    swapper.join();
    Descriptor restored;
    assert(acquire(host, "dir/file", restored) == 0);
    assert(restored.read() == "allowed");
    std::printf("OWNED_READ_RACE_SAFE=%u REFUSED=%u\n", admitted, rejected);
#else
    assert(retained.read() == "allowed");
#endif
}

} // namespace

int main() {
    Scratch scratch;
    test_lifecycle_and_policy(scratch.root);
    test_symlinks_and_replacement(scratch.root);
    std::puts("[PASS] Native owned-read descriptor lifetime, overlay and legacy VFS contracts");
}
