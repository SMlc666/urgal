#include "urgal_vfs_api.h"

#include <cassert>
#include <cerrno>
#include <cstdio>
#include <cstring>
#include <map>
#include <string>
#include <vector>

namespace {

struct MemFile {
    std::vector<uint8_t> data;
    bool from_overlay = false;
};

struct MemVfs {
    std::map<std::string, MemFile> files;
    std::map<std::string, std::vector<uint8_t>> archive_overlays;
};

struct MemHandle {
    const std::vector<uint8_t>* data = nullptr;
    size_t pos = 0;
};

int32_t mem_stat(void* ctx, const char* path_utf8, UrgalVfsStat* out_stat) {
    if (!ctx || !path_utf8 || !out_stat) return -EINVAL;
    auto* vfs = static_cast<MemVfs*>(ctx);
    auto it = vfs->files.find(path_utf8);
    if (it == vfs->files.end()) return -ENOENT;
    out_stat->kind = URGAL_VFS_KIND_FILE;
    out_stat->flags = it->second.from_overlay ? 2u : 0u;
    out_stat->size_bytes = it->second.data.size();
    out_stat->mtime_unix_ms = 0;
    return 0;
}

int32_t mem_read_dir(void* ctx, const char* path_utf8, UrgalVfsDirEntryCb cb, void* cb_user) {
    if (!ctx || !path_utf8 || !cb) return -EINVAL;
    auto* vfs = static_cast<MemVfs*>(ctx);
    std::string prefix(path_utf8);
    if (!prefix.empty() && prefix.back() != '/') prefix.push_back('/');
    for (const auto& [k, _] : vfs->files) {
        if (k.rfind(prefix, 0) == 0) {
            std::string name = k.substr(prefix.size());
            if (name.find('/') == std::string::npos) {
                int32_t rc = cb(cb_user, name.c_str(), static_cast<uint32_t>(name.size()), URGAL_VFS_KIND_FILE);
                if (rc != 0) break;
            }
        }
    }
    return 0;
}

int32_t mem_open_read(void* ctx, const char* path_utf8, UrgalVfsFileHandle* out_handle) {
    if (!ctx || !path_utf8 || !out_handle) return -EINVAL;
    auto* vfs = static_cast<MemVfs*>(ctx);
    auto it = vfs->files.find(path_utf8);
    if (it == vfs->files.end()) return -ENOENT;
    out_handle->opaque = new MemHandle{&it->second.data, 0};
    return 0;
}

int64_t mem_file_read(void*, UrgalVfsFileHandle handle, uint8_t* dst, size_t len) {
    auto* h = static_cast<MemHandle*>(handle.opaque);
    if (!h || !h->data) return -EBADF;
    if (h->pos >= h->data->size()) return 0;
    size_t avail = h->data->size() - h->pos;
    size_t take = len < avail ? len : avail;
    std::memcpy(dst, h->data->data() + h->pos, take);
    h->pos += take;
    return static_cast<int64_t>(take);
}

int64_t mem_file_seek(void*, UrgalVfsFileHandle handle, int64_t offset, uint32_t origin) {
    auto* h = static_cast<MemHandle*>(handle.opaque);
    if (!h || !h->data) return -EBADF;
    int64_t base = 0;
    if (origin == URGAL_VFS_SEEK_SET) base = 0;
    else if (origin == URGAL_VFS_SEEK_CUR) base = static_cast<int64_t>(h->pos);
    else if (origin == URGAL_VFS_SEEK_END) base = static_cast<int64_t>(h->data->size());
    else return -EINVAL;
    int64_t next = base + offset;
    if (next < 0 || static_cast<uint64_t>(next) > h->data->size()) return -EINVAL;
    h->pos = static_cast<size_t>(next);
    return next;
}

void mem_file_close(void*, UrgalVfsFileHandle handle) {
    delete static_cast<MemHandle*>(handle.opaque);
}

int32_t mem_read_all(void* ctx, const char* path_utf8, UrgalVfsAllocCb alloc_cb, void* cb_user) {
    if (!ctx || !path_utf8 || !alloc_cb) return -EINVAL;
    auto* vfs = static_cast<MemVfs*>(ctx);
    auto it = vfs->files.find(path_utf8);
    if (it == vfs->files.end()) return -ENOENT;
    uint8_t* ptr = nullptr;
    int32_t rc = alloc_cb(cb_user, it->second.data.size(), &ptr);
    if (rc != 0 || (!ptr && !it->second.data.empty())) return rc != 0 ? rc : -ENOMEM;
    if (!it->second.data.empty()) {
        std::memcpy(ptr, it->second.data.data(), it->second.data.size());
    }
    return 0;
}

int32_t mem_read_archive_entry(
    void* ctx,
    const char* archive_id_utf8,
    const char* inner_path_utf8,
    UrgalVfsAllocCb alloc_cb,
    void* cb_user
) {
    if (!ctx || !archive_id_utf8 || !inner_path_utf8 || !alloc_cb) return -EINVAL;
    auto* vfs = static_cast<MemVfs*>(ctx);
    std::string key = std::string(archive_id_utf8) + "::" + inner_path_utf8;
    auto it = vfs->archive_overlays.find(key);
    if (it == vfs->archive_overlays.end()) return -ENOENT;
    uint8_t* ptr = nullptr;
    int32_t rc = alloc_cb(cb_user, it->second.size(), &ptr);
    if (rc != 0 || (!ptr && !it->second.empty())) return rc != 0 ? rc : -ENOMEM;
    if (!it->second.empty()) {
        std::memcpy(ptr, it->second.data(), it->second.size());
    }
    return 0;
}

int32_t mem_write_all(void* ctx, const char* path_utf8, const uint8_t* data, size_t len) {
    if (!ctx || !path_utf8) return -EINVAL;
    auto* vfs = static_cast<MemVfs*>(ctx);
    vfs->files[path_utf8] = MemFile{std::vector<uint8_t>(data, data + len), false};
    return 0;
}

int32_t mem_create_dir_all(void*, const char*) { return 0; }

int32_t mem_remove_file(void* ctx, const char* path_utf8) {
    if (!ctx || !path_utf8) return -EINVAL;
    auto* vfs = static_cast<MemVfs*>(ctx);
    return vfs->files.erase(path_utf8) ? 0 : -ENOENT;
}

int32_t mem_remove_dir_all(void*, const char*) { return 0; }

int32_t vec_alloc(void* user_data, size_t len, uint8_t** out_ptr) {
    auto* out = static_cast<std::vector<uint8_t>*>(user_data);
    out->resize(len);
    *out_ptr = out->data();
    return 0;
}

int32_t collect_entry(void* user_data, const char* name_utf8, uint32_t name_len, uint32_t kind) {
    if (kind != URGAL_VFS_KIND_FILE) return 0;
    auto* names = static_cast<std::vector<std::string>*>(user_data);
    names->emplace_back(name_utf8, name_len);
    return 0;
}

} // namespace

int main() {
    MemVfs mem;
    mem.files["game/script.txt"] = MemFile{{'P', 'A', 'T', 'C', 'H'}, true};
    mem.archive_overlays["scene.pck::title.ss"] = {'O', 'V', 'E', 'R'};

    UrgalVfsV1 api{};
    api.abi_version = URGAL_VFS_ABI_VERSION_1;
    api.struct_size = sizeof(UrgalVfsV1);
    api.ctx = &mem;
    api.stat = mem_stat;
    api.read_dir = mem_read_dir;
    api.open_read = mem_open_read;
    api.file_read = mem_file_read;
    api.file_seek = mem_file_seek;
    api.file_close = mem_file_close;
    api.read_all = mem_read_all;
    api.read_archive_entry = mem_read_archive_entry;
    api.write_all = mem_write_all;
    api.create_dir_all = mem_create_dir_all;
    api.remove_file = mem_remove_file;
    api.remove_dir_all = mem_remove_dir_all;

    // 1. Stat overlay bit & size
    UrgalVfsStat st{};
    assert(api.stat(api.ctx, "game/script.txt", &st) == 0);
    assert(st.kind == URGAL_VFS_KIND_FILE);
    assert(st.flags == 2u);
    assert(st.size_bytes == 5u);
    assert(api.stat(api.ctx, "game/missing.txt", &st) == -ENOENT);

    // 2. Streaming open/seek/read
    UrgalVfsFileHandle h{};
    assert(api.open_read(api.ctx, "game/script.txt", &h) == 0);
    assert(api.file_seek(api.ctx, h, 2, URGAL_VFS_SEEK_SET) == 2);
    uint8_t buf[3]{};
    assert(api.file_read(api.ctx, h, buf, 3) == 3);
    assert(std::memcmp(buf, "TCH", 3) == 0);
    assert(api.file_read(api.ctx, h, buf, 3) == 0);
    api.file_close(api.ctx, h);

    // 3. Zero-copy read_all via host allocator callback
    std::vector<uint8_t> all;
    assert(api.read_all(api.ctx, "game/script.txt", vec_alloc, &all) == 0);
    assert(all.size() == 5u && std::memcmp(all.data(), "PATCH", 5) == 0);

    // 4. Archive-entry overlay lookup
    std::vector<uint8_t> ov;
    assert(api.read_archive_entry(api.ctx, "scene.pck", "title.ss", vec_alloc, &ov) == 0);
    assert(ov.size() == 4u && std::memcmp(ov.data(), "OVER", 4) == 0);
    assert(api.read_archive_entry(api.ctx, "scene.pck", "miss.ss", vec_alloc, &ov) == -ENOENT);

    // 5. Write / read_dir / remove
    const uint8_t sv[] = {'S', 'A', 'V'};
    assert(api.write_all(api.ctx, "game/slot01.sav", sv, sizeof(sv)) == 0);
    std::vector<std::string> names;
    assert(api.read_dir(api.ctx, "game", collect_entry, &names) == 0);
    assert(names.size() == 2u);
    assert(api.remove_file(api.ctx, "game/slot01.sav") == 0);

    std::puts("[PASS] test_vfs_api: UrgalVfsV1 contract verified");
    return 0;
}
