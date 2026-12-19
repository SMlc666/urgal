#pragma once

#include <cstdint>
#include <cstdio>
#include <limits>
#include <memory>
#include <new>
#include <string>
#ifndef _WIN32
#include <sys/types.h>
#endif

namespace urgal {
// Local files and Godot virtual files share the same seek contract. Never
// pass a SAF URI to libc or materialize an entire archive in app storage.
struct Reader {
    virtual ~Reader() = default;
    virtual bool seek(uint64_t offset) = 0;
    virtual size_t read(uint8_t* dst, size_t count) = 0;
    uint64_t length = 0;
    using Ptr = std::unique_ptr<Reader>;
    static inline Ptr (*open_virtual)(const std::string&) = nullptr;
    static Ptr open(const std::string& path);
};

class LocalReader final : public Reader {
#ifdef _WIN32
    using FileOffset = int64_t;
    static int reposition(std::FILE* fp, FileOffset offset, int origin) {
        return ::_fseeki64(fp, offset, origin);
    }
    static FileOffset tell(std::FILE* fp) { return ::_ftelli64(fp); }
#else
    using FileOffset = off_t;
    static int reposition(std::FILE* fp, FileOffset offset, int origin) {
        return ::fseeko(fp, offset, origin);
    }
    static FileOffset tell(std::FILE* fp) { return ::ftello(fp); }
#endif

    std::FILE* fp;
    uint64_t position = 0;

    explicit LocalReader(std::FILE* file) : fp(file) {}

    friend struct Reader;

public:
    LocalReader(const LocalReader&) = delete;
    LocalReader& operator=(const LocalReader&) = delete;
    ~LocalReader() override { std::fclose(fp); }

    bool seek(uint64_t offset) override {
        if (offset > length || offset > static_cast<uint64_t>(std::numeric_limits<FileOffset>::max()) ||
            reposition(fp, static_cast<FileOffset>(offset), SEEK_SET) != 0) {
            return false;
        }
        position = offset;
        return true;
    }

    size_t read(uint8_t* dst, size_t count) override {
        if (!dst || count == 0 || position >= length) return 0;
        const uint64_t remaining = length - position;
        if (count > remaining) count = static_cast<size_t>(remaining);
        const size_t n = std::fread(dst, 1, count, fp);
        position += n;
        return n;
    }
};

inline Reader::Ptr Reader::open(const std::string& path) {
    if (path.empty() || path.find('\0') != std::string::npos) return {};
    if (path.starts_with("content://") || path.starts_with("user://") || path.starts_with("res://"))
        return open_virtual ? open_virtual(path) : nullptr;
    auto* fp = std::fopen(path.c_str(), "rb");
    if (!fp) return {};
    auto file = std::unique_ptr<LocalReader>(new (std::nothrow) LocalReader(fp));
    if (!file) {
        std::fclose(fp);
        return {};
    }
    if (LocalReader::reposition(fp, 0, SEEK_END)) return {};
    const auto size = LocalReader::tell(fp);
    if (size < 0) return {};
    file->length = static_cast<uint64_t>(size);
    if (!file->seek(0)) return {};
    return file;
}
} // namespace urgal
