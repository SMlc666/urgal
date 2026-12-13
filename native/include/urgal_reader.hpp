#pragma once

#include <cstdint>
#include <cstdio>
#include <memory>
#include <string>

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
    std::FILE* fp;
public:
    explicit LocalReader(std::FILE* file) : fp(file) {}
    ~LocalReader() override { std::fclose(fp); }
    bool seek(uint64_t offset) override {
        return offset <= length && std::fseek(fp, static_cast<long>(offset), SEEK_SET) == 0;
    }
    size_t read(uint8_t* dst, size_t count) override {
        return count ? std::fread(dst, 1, count, fp) : 0;
    }
};

inline Reader::Ptr Reader::open(const std::string& path) {
    if (path.starts_with("content://") || path.starts_with("user://") || path.starts_with("res://"))
        return open_virtual ? open_virtual(path) : nullptr;
    auto* fp = std::fopen(path.c_str(), "rb");
    if (!fp) return {};
    auto file = std::make_unique<LocalReader>(fp);
    if (std::fseek(fp, 0, SEEK_END)) return {};
    const auto size = std::ftell(fp);
    if (size < 0) return {};
    file->length = static_cast<uint64_t>(size);
    if (!file->seek(0)) return {};
    return file;
}
} // namespace urgal
