#ifndef URGAL_TEST_FIXTURE_DOCUMENT_PROVIDER_HPP
#define URGAL_TEST_FIXTURE_DOCUMENT_PROVIDER_HPP

#include "core_host_state.hpp"

namespace urgal::test {
namespace fs = std::filesystem;
using urgal::local_vfs::to_utf8;

// Test the production delegated union against an ordinary local fixture.
// This does not pretend to be an actual Android DocumentProvider.
struct FixtureProvider final : urgal::gdext::core_host::VfsReadProvider {
    std::string root;
    bool malformed = false;
    bool denied = false;
    size_t opens = 0;
    size_t owned_opens = 0;
    bool owns = true;
    explicit FixtureProvider(const fs::path& path) : root(to_utf8(path)) {}
    int32_t stat(const std::string& rel, UrgalVfsStat& out) override {
        urgal::local_vfs::CheckedPath found;
        const auto rc = urgal::local_vfs::checked_child(root, rel, false, false, found);
        if (rc != 0) return rc;
        const bool file = fs::is_regular_file(found.status);
        out = {static_cast<uint32_t>(file ? URGAL_VFS_KIND_FILE : URGAL_VFS_KIND_DIR),
               URGAL_VFS_FLAG_READONLY, file ? fs::file_size(found.path) : 0, 0};
        return 0;
    }
    int32_t read_dir(const std::string& rel, urgal::gdext::core_host::VfsEntries& out) override {
        if (denied) return -EACCES;
        urgal::local_vfs::CheckedPath found;
        const auto rc = urgal::local_vfs::checked_child(root, rel, false, false, found);
        if (rc != 0) return rc;
        if (!fs::is_directory(found.status)) return -ENOTDIR;
        for (const auto& entry : fs::directory_iterator(found.path)) {
            out.emplace_back(to_utf8(entry.path().filename()),
                             entry.is_regular_file() ? URGAL_VFS_KIND_FILE : URGAL_VFS_KIND_DIR);
        }
        if (malformed) out.emplace_back("../escape", URGAL_VFS_KIND_FILE);
        return 0;
    }
    int32_t open(const std::string& rel, urgal::Reader::Ptr& out) override {
        urgal::local_vfs::CheckedPath found;
        const auto rc = urgal::local_vfs::checked_child(root, rel, false, false, found);
        if (rc != 0) return rc;
        if (!fs::is_regular_file(found.status)) return -EISDIR;
        out = urgal::Reader::open(to_utf8(found.path));
        ++opens;
        return out ? 0 : -EIO;
    }
    int32_t open_owned(const std::string& rel, urgal::local_vfs::OwnedNativeRead& out) override {
        ++opens;
        if (!owns) return URGAL_VFS_OWNED_READ_UNSUPPORTED;
        ++owned_opens;
        return urgal::local_vfs::open_owned_resource(root, rel, out);
    }
};


} // namespace urgal::test
#endif
