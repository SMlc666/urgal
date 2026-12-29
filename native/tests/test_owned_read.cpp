// Asset-free test of the actual production host-owned resource descriptor API.
#include "core_host_state.hpp"
#include "urgal_local_vfs_path.hpp"
#include "fixture_document_provider.hpp"

#include <algorithm>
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
# if defined(__linux__)
#  include <sys/wait.h>
# endif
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
    return host.vfs.owned_read.open_owned_read(host.vfs.owned_read.base.ctx, path, &output.view);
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
        const auto& old = host.vfs.owned_read.base;
        assert(urgal_vfs_validate_v1(&old));
        assert(old.struct_size == sizeof(UrgalVfsSaveWriterApiV1));
        const auto* extension = &host.vfs.owned_read;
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
        Descriptor patch;
        assert(acquire(host, "asset", patch) == 0 && patch.read() == "patch");
        assert(provider->calls == 0);
        host.overlay_dir.clear();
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

using urgal::test::FixtureProvider;

void test_provider_projection(const fs::path& root) {
    const auto base = root / "delegated";
    const auto overlay = root / "delegated-overlay";
    const auto save = root / "delegated-save";
    write(base / "asset", "base");
    write(base / "original", "original");
    write(base / "source" / "hidden", "hidden-base");
    write(base / "tree" / "lower", "lower");
    write(base / "shadow_dir", "base-file");
    write(base / "shadow_file" / "lower", "base-dir");
    write(base / "@save" / "slot", "wrong");
    write(overlay / "asset", "patch");
    write(overlay / "tree" / "upper", "upper");
    write(overlay / "source" / "exposed", "virtual");
    write(overlay / "shadow_dir" / "item", "overlay-dir");
    write(overlay / "shadow_file", "overlay-file");
    write(save / "slot", "save");
    Descriptor retained;
    {
        UrgalCoreHostInstance host;
        host.game_dir = std::string(urgal::gdext::core_host::kProviderGameRoot);
        host.overlay_dir = to_utf8(overlay);
        host.save_dir = to_utf8(save);
        host.base_exclusions = {"source"};
        auto provider = std::make_unique<FixtureProvider>(base);
        auto* observed = provider.get();
        host.read_provider = std::move(provider);
        init_host_tables(&host);
        auto& vfs = host.vfs.owned_read.base;
        const auto read_legacy = [&](const char* name) {
            UrgalVfsFileHandle h{};
            assert(vfs.open_read(vfs.ctx, name, &h) == 0);
            uint8_t buffer[32]{};
            const auto n = vfs.file_read(vfs.ctx, h, buffer, sizeof(buffer));
            assert(n >= 0);
            vfs.file_close(vfs.ctx, h);
            return std::string(reinterpret_cast<const char*>(buffer), static_cast<size_t>(n));
        };
        assert(read_legacy("asset") == "patch" && observed->opens == 0);
        assert(read_legacy("original") == "original" && observed->opens == 1);
        assert(read_legacy("@save/slot") == "save" && observed->opens == 1);
        UrgalVfsStat info{};
        assert(vfs.stat(vfs.ctx, "asset", &info) == 0 && (info.flags & URGAL_VFS_FLAG_FROM_OVERLAY_PATCH));
        assert(vfs.stat(vfs.ctx, "original", &info) == 0 && info.size_bytes == 8);
        assert(vfs.stat(vfs.ctx, "source/hidden", &info) == -ENOENT);
        assert(vfs.stat(vfs.ctx, "source/exposed", &info) == 0);
        using Names = std::vector<std::string>;
        const auto collect = [](void* ctx, const char* name, uint32_t len, uint32_t) -> int32_t {
            static_cast<Names*>(ctx)->emplace_back(name, len);
            return 0;
        };
        const auto list = [&](const char* path, int32_t expected) {
            Names names;
            assert(vfs.read_dir(vfs.ctx, path, collect, &names) == expected);
            std::sort(names.begin(), names.end());
            return names;
        };
        assert(list("", 0) == Names({"asset", "original", "shadow_dir", "shadow_file", "source", "tree"}));
        assert(list("tree", 0) == Names({"lower", "upper"}));
        assert(list("source", 0) == Names({"exposed"}));
        assert(list("shadow_dir", 0) == Names({"item"}));
        assert(list("shadow_file", -ENOTDIR).empty());
        assert(list("@save", 0) == Names({"slot"}));
        observed->malformed = true;
        assert(list("", -EIO).empty());
        observed->malformed = false;
        observed->denied = true;
        assert(list("", -EACCES).empty()); // not a partial overlay-only inventory
        observed->denied = false;
        Descriptor refuse;
        assert(acquire(host, "source/hidden", refuse) == -ENOENT);
        assert(acquire(host, "@save/slot", refuse) == -EPERM);
        assert(acquire(host, "original", retained) == 0);
        host.reset_vfs_session();
    }
    // The worker's independently owned read remains valid after host/provider teardown.
    std::thread worker([&] { assert(retained.read() == "original"); retained.close(); });
    worker.join();
}

#if !defined(_WIN32)
void test_borrowed_descriptor(const fs::path& root) {
    using namespace urgal::local_vfs;
    const auto path = root / "borrowed";
    write(path, "source");
    const int original = ::open(path.c_str(), O_RDONLY | O_CLOEXEC);
    assert(original >= 0);
    OwnedNativeRead out;
    assert(duplicate_borrowed_resource(original, 7, out) == -EIO && out.empty());
    assert(::lseek(original, 3, SEEK_SET) == 3);
    assert(duplicate_borrowed_resource(original, 6, out) == 0 && out.fd != original);
    assert(::fcntl(out.fd, F_GETFD) & FD_CLOEXEC);
    assert(::close(original) == 0);
    char bytes[6]{};
    assert(::read(out.fd, bytes, sizeof(bytes)) == 6 && std::string(bytes,6) == "source");
    const int writable = ::open(path.c_str(), O_RDWR | O_CLOEXEC);
    assert(writable >= 0);
    OwnedNativeRead bad;
    assert(duplicate_borrowed_resource(writable, 6, bad) == URGAL_VFS_OWNED_READ_UNSUPPORTED && bad.empty());
    ::close(writable);
    int pipefd[2];
    assert(::pipe(pipefd) == 0);
    assert(duplicate_borrowed_resource(pipefd[0], 0, bad) == URGAL_VFS_OWNED_READ_UNSUPPORTED && bad.empty());
    ::close(pipefd[0]); ::close(pipefd[1]);
    const auto large = root / "borrowed-large";
    const auto offset = (int64_t{1} << 31) + 13;
    const int writer = ::open(large.c_str(), O_CREAT | O_RDWR | O_CLOEXEC, 0600);
    assert(writer >= 0 && ::lseek(writer, offset, SEEK_SET) == offset && ::write(writer, "!", 1) == 1);
    ::close(writer);
    const int fd = ::open(large.c_str(), O_RDONLY | O_CLOEXEC);
    assert(fd >= 0 && duplicate_borrowed_resource(fd, static_cast<uint64_t>(offset + 1), bad) == 0);
    ::close(fd);
    assert(::lseek(bad.fd, offset, SEEK_SET) == offset && ::read(bad.fd, bytes, 1) == 1 && bytes[0] == '!');
}
#endif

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

void test_exact_base_projection(const fs::path& root) {
    const auto base = root / "projection-base";
    const auto overlay = base / "patches" / "blue" / "overlay";
    const auto save = root / "projection-save";
    write(base / "system.arc", "base");
    write(overlay / "system.arc", "overlay");
    write(base / "patches" / "nearby" / "system.arc", "ordinary");
    write(base / "patches" / "blue2" / "system.arc", "sibling");
    write(overlay / "patches" / "blue" / "virtual", "virtual");
    write(save / "patches" / "blue" / "slot", "save");
    UrgalCoreHostInstance host;
    host.game_dir = to_utf8(base);
    host.save_dir = to_utf8(save);
    host.base_exclusions.push_back("patches/blue");
    init_host_tables(&host);
    auto& vfs = host.vfs.owned_read.base;
    using Names = std::vector<std::string>;
    auto list = [&](const char* path) {
        Names result;
        const auto collect = [](void* ctx, const char* name, uint32_t len, uint32_t) -> int32_t {
            static_cast<Names*>(ctx)->emplace_back(name, len);
            return 0;
        };
        assert(vfs.read_dir(vfs.ctx, path, collect, &result) == 0);
        return result;
    };
    auto names = list("patches");
    assert(std::find(names.begin(), names.end(), "blue") == names.end());
    assert(std::find(names.begin(), names.end(), "blue2") != names.end());
    assert(std::find(names.begin(), names.end(), "nearby") != names.end());
    Descriptor original;
    assert(acquire(host, "system.arc", original) == 0 && original.read() == "base");
    UrgalVfsStat hidden{};
    assert(vfs.stat(vfs.ctx, "patches/blue/overlay/system.arc", &hidden) == -ENOENT);
    UrgalVfsFileHandle old_token{};
    assert(vfs.open_read(vfs.ctx, "patches/blue/overlay/system.arc", &old_token) == -ENOENT);
    Descriptor denied;
    assert(acquire(host, "patches/blue/overlay/system.arc", denied) == -ENOENT);
    Descriptor sibling;
    assert(acquire(host, "patches/blue2/system.arc", sibling) == 0 && sibling.read() == "sibling");
    Descriptor ordinary;
    assert(acquire(host, "patches/nearby/system.arc", ordinary) == 0 && ordinary.read() == "ordinary");

    host.overlay_dir = to_utf8(overlay);
    Descriptor selected;
    assert(acquire(host, "system.arc", selected) == 0 && selected.read() == "overlay");
    names = list("patches");
    assert(std::count(names.begin(), names.end(), "blue") == 1); // actual overlay mount
    Descriptor virtual_mount;
    assert(acquire(host, "patches/blue/virtual", virtual_mount) == 0 && virtual_mount.read() == "virtual");
    assert(acquire(host, "patches/blue/overlay/system.arc", denied) == -ENOENT);
    assert(vfs.stat(vfs.ctx, "@save/patches/blue/slot", &hidden) == 0 && hidden.size_bytes == 4);
    assert(acquire(host, "@save/patches/blue/slot", denied) < 0); // save not detached
    const uint8_t replacement[] = {'s', 'a', 'v', 'e', '2'};
    assert(vfs.write_all(vfs.ctx, "@save/patches/blue/slot", replacement, sizeof(replacement)) == 0);
    assert(vfs.stat(vfs.ctx, "@save/patches/blue/slot", &hidden) == 0 && hidden.size_bytes == 5);
    host.destroy_instance();
    assert(host.base_exclusions.empty()); // no stale projection on next session
}

void test_save_writer_lease(const fs::path& root) {
    const auto save = root / "writer-save";
    const auto other = root / "other-writer-save";
    fs::create_directory(save);
    fs::create_directory(other);
    UrgalCoreHostInstance a;
    UrgalCoreHostInstance b;
    UrgalCoreHostInstance c;
    for (auto* host : {&a, &b, &c}) init_host_tables(host);
    a.save_dir = b.save_dir = to_utf8(save);
    c.save_dir = to_utf8(other);
    uint64_t first = 0;
    uint64_t independent = 0;
    uint64_t refused = 999;
    assert(a.vfs.acquire_save_writer(&a, &first) == 0 && first);
    assert(a.vfs.acquire_save_writer(&a, &refused) == -EBUSY && refused == 0);
    assert(b.vfs.acquire_save_writer(&b, &refused) == URGAL_VFS_SAVE_WRITER_BUSY && refused == 0);
    assert(c.vfs.acquire_save_writer(&c, &independent) == 0 && independent != first);
    assert(b.vfs.release_save_writer(&b, first) != 0);
    assert(a.vfs.release_save_writer(&a, independent) != 0);
    std::thread foreign([&] {
        uint64_t token = 111;
        assert(a.vfs.acquire_save_writer(&a, &token) == -EPERM && token == 0);
        assert(a.vfs.release_save_writer(&a, first) == -EPERM);
    });
    foreign.join();
    assert(b.vfs.acquire_save_writer(&b, &refused) == URGAL_VFS_SAVE_WRITER_BUSY);
    const uint8_t bytes[] = {'o','w','n','e','d'};
    auto& avfs = a.vfs.owned_read.base;
    assert(avfs.write_all(&a, "@save/slot", bytes, sizeof(bytes)) == 0);
    assert(std::distance(fs::directory_iterator(save), fs::directory_iterator{}) == 1); // no lock artifact
    assert(a.vfs.release_save_writer(&a, first) == 0);
    uint64_t next = 0;
    assert(b.vfs.acquire_save_writer(&b, &next) == 0 && next != first);
    assert(b.vfs.release_save_writer(&b, first) != 0);
    assert(a.vfs.acquire_save_writer(&a, &refused) == URGAL_VFS_SAVE_WRITER_BUSY);
    b.destroy_instance(); // rollback/ordinary teardown also releases the lease
    assert(a.vfs.acquire_save_writer(&a, &next) == 0 && next != first);
    assert(a.vfs.release_save_writer(&a, next) == 0);
    a.save_dir.clear();
    assert(a.vfs.acquire_save_writer(&a, &refused) == -EROFS);
    assert(c.vfs.release_save_writer(&c, independent) == 0);
#if !defined(_WIN32)
    const auto linked = root / "writer-link";
    fs::create_directory_symlink(save, linked);
    a.save_dir = to_utf8(linked);
    assert(a.vfs.acquire_save_writer(&a, &refused) != 0 && refused == 0);
#endif
}

#if defined(__linux__) && defined(O_PATH)
void test_search_only_save_ancestor(const fs::path& root) {
    // Android's app-private files are reached through parents that the app
    // may search but cannot list. Reproduce real Unix permissions with the
    // unprivileged test process (no chmod of any external/user directory).
    if (::geteuid() == 0) {
        std::puts("SEARCH_ONLY_SAVE_ANCESTOR=NOT_RUN_ROOT");
        return;
    }
    const auto ancestor = root / "search-only";
    const auto save = ancestor / "private" / "saves";
    const auto other = ancestor / "private" / "other";
    fs::create_directories(save);
    fs::create_directory(other);
    struct RestoreMode {
        fs::path path;
        ~RestoreMode() { assert(::chmod(path.c_str(), S_IRWXU) == 0); }
    } restore{ancestor};
    assert(::chmod(ancestor.c_str(), S_IXUSR) == 0);
    errno = 0;
    const int cannot_list = ::open(ancestor.c_str(), O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    assert(cannot_list == -1 && errno == EACCES);
    urgal::local_vfs::CheckedPath checked;
    assert(urgal::local_vfs::checked_absolute(to_utf8(save), false, checked) == 0 &&
           fs::is_directory(checked.status) && checked.path == save);
    urgal::local_vfs::OwnedNativeRead directory;
    const auto descriptor_rc = urgal::local_vfs::open_owned_directory(save, directory);
    if (descriptor_rc != 0) {
        std::fprintf(stderr, "Search-only ancestor directory descriptor returned %d\n", descriptor_rc);
    }
    assert(descriptor_rc == 0 && !directory.empty());
    assert((::fcntl(directory.fd, F_GETFL) & O_PATH) == 0); // real final directory for flock
    struct stat info{};
    assert(::fstat(directory.fd, &info) == 0 && S_ISDIR(info.st_mode));
    UrgalCoreHostInstance first, second, separate;
    for (auto* host : {&first, &second, &separate}) init_host_tables(host);
    first.save_dir = second.save_dir = to_utf8(save);
    separate.save_dir = to_utf8(other);
    uint64_t token = 0, refused = 999, unrelated = 0;
    assert(first.vfs.acquire_save_writer(&first, &token) == 0 && token);
    assert(second.vfs.acquire_save_writer(&second, &refused) == URGAL_VFS_SAVE_WRITER_BUSY && refused == 0);
    assert(separate.vfs.acquire_save_writer(&separate, &unrelated) == 0 && unrelated);
    // Independent process opens its own directory descriptor. The inherited
    // parent lock stays alive while the competing process is denied.
    const pid_t child = ::fork();
    assert(child >= 0);
    if (child == 0) {
        UrgalCoreHostInstance competitor;
        init_host_tables(&competitor);
        competitor.save_dir = to_utf8(save);
        uint64_t candidate = 123;
        const auto rc = competitor.vfs.acquire_save_writer(&competitor, &candidate);
        ::_exit(rc == URGAL_VFS_SAVE_WRITER_BUSY && candidate == 0 ? 0 : 1);
    }
    int status = 0;
    assert(::waitpid(child, &status, 0) == child && WIFEXITED(status) && WEXITSTATUS(status) == 0);
    const uint8_t bytes[] = {'s', 'a', 'v', 'e'};
    assert(first.vfs.owned_read.base.write_all(&first, "@save/slot", bytes, sizeof(bytes)) == 0);
    assert(std::distance(fs::directory_iterator(save), fs::directory_iterator{}) == 1);
    assert(first.vfs.release_save_writer(&first, token) == 0);
    assert(second.vfs.acquire_save_writer(&second, &token) == 0 && token);
    second.destroy_instance();
    assert(first.vfs.acquire_save_writer(&first, &token) == 0 && token);
    assert(first.vfs.release_save_writer(&first, token) == 0);
    assert(separate.vfs.release_save_writer(&separate, unrelated) == 0);
    // Reject a linked descendant rather than canonicalizing arbitrary
    // aliases while walking through the search-only parent.
    const auto link = ancestor / "private" / "link";
    fs::create_directory_symlink(save, link);
    first.save_dir = to_utf8(link);
    assert(first.vfs.acquire_save_writer(&first, &refused) != 0 && refused == 0);
    urgal::local_vfs::OwnedNativeRead rejected;
    assert(urgal::local_vfs::open_owned_directory(link, rejected) != 0 && rejected.empty());
    std::puts("SEARCH_ONLY_SAVE_ANCESTOR=PASS EXCLUSIVE_PROCESS_REACQUIRE NO_LINK NO_ARTIFACT");
}
#endif

} // namespace

int main() {
    Scratch scratch;
    test_lifecycle_and_policy(scratch.root);
    test_provider_projection(scratch.root);
#if !defined(_WIN32)
    test_borrowed_descriptor(scratch.root);
#endif
    test_symlinks_and_replacement(scratch.root);
    test_exact_base_projection(scratch.root);
    test_save_writer_lease(scratch.root);
#if defined(__linux__) && defined(O_PATH)
    test_search_only_save_ancestor(scratch.root);
#endif
    std::puts("[PASS] Native owned-read descriptor lifetime, overlay, writer lease and legacy VFS contracts");
}
