#include "entis_codec.hpp"
#include "urgal_reader.hpp"

#include <algorithm>
#include <array>
#include <chrono>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <memory>
#include <string_view>
#include <vector>
#ifdef _WIN32
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#include <winioctl.h>
#endif

namespace {
using Bytes = std::vector<uint8_t>;
using urgal::Reader;
using urgal::entis::NoaArchive;
using urgal::entis::inspect_eri_header;

void append_bytes(Bytes& out, std::string_view bytes) {
    out.insert(out.end(), bytes.begin(), bytes.end());
}

void append_u32(Bytes& out, uint32_t v) {
    for (unsigned shift = 0; shift < 32; shift += 8)
        out.push_back(static_cast<uint8_t>(v >> shift));
}

void append_u64(Bytes& out, uint64_t v) {
    for (unsigned shift = 0; shift < 64; shift += 8)
        out.push_back(static_cast<uint8_t>(v >> shift));
}

void append_section(Bytes& out, std::string_view tag, const Bytes& contents) {
    append_bytes(out, tag);
    append_u64(out, contents.size());
    out.insert(out.end(), contents.begin(), contents.end());
}

Bytes entis_header(std::string_view marker, uint32_t id) {
    Bytes out{'E', 'n', 't', 'i', 's', 0x1a, 0, 0};
    append_u32(out, id);
    append_u32(out, 0);
    append_bytes(out, marker);
    out.resize(64);
    return out;
}

Bytes fixture_archive() {
    Bytes out = entis_header("ERISA-Archive file", 0x02000400u);
    Bytes directory;
    append_u32(directory, 2);
    append_u64(directory, 0);
    append_u32(directory, 0x10); // Directory includes optional metadata.
    append_u32(directory, 0);
    append_u64(directory, 0);
    append_u64(directory, 0);
    append_u32(directory, 1);
    directory.push_back(0);
    append_u32(directory, 3);
    append_bytes(directory, "dir");

    constexpr std::string_view entry_name = "entry.bin";
    const auto file_section_relative_offset = 16 + directory.size() + 40 + entry_name.size();
    append_u64(directory, 4);
    append_u32(directory, 0); // Regular uncompressed file.
    append_u32(directory, 0);
    append_u64(directory, file_section_relative_offset);
    append_u64(directory, 0);
    append_u32(directory, 0);
    append_u32(directory, entry_name.size());
    append_bytes(directory, entry_name);
    append_section(out, "DirEntry", directory);
    append_section(out, "filedata", Bytes{'D', 'A', 'T', 'A', 0}); // On-disk padding.
    return out;
}

class MemoryReader final : public Reader {
    const Bytes& bytes;
    size_t position = 0;
public:
    explicit MemoryReader(const Bytes& source) : bytes(source) { length = bytes.size(); }
    bool seek(uint64_t offset) override {
        if (offset > length) return false;
        position = static_cast<size_t>(offset);
        return true;
    }
    size_t read(uint8_t* dst, size_t count) override {
        count = std::min(count, bytes.size() - position);
        if (!count || !dst) return 0;
        std::copy_n(bytes.data() + position, count, dst);
        position += count;
        return count;
    }
};

constexpr std::string_view memory_path = "content://org.urgal.test/tree/fixture#archive.noa";
const Bytes memory_archive = fixture_archive();

bool check_archive(const std::string& path) {
    NoaArchive archive;
    std::string error;
    return archive.open(path, &error) && error.empty() && archive.entries().size() == 2 &&
           archive.entries()[0].name == "dir" && archive.entries()[0].attribute == 0x10 &&
           archive.entries()[1].name == "entry.bin" &&
           archive.read_raw_entry("ENTRY.BIN") == Bytes({'D', 'A', 'T', 'A'}) &&
           archive.read_raw_entry("missing").empty() && archive.read_raw_entry("dir").empty();
}

bool test_eri() {
    auto eri = entis_header("Entis image fixture", 0);
    Bytes sub, image;
    for (const uint32_t v : {0u, 1u, 32u, static_cast<uint32_t>(-16), 24u, 0u, 3u})
        append_u32(image, v);
    append_section(sub, "Unknown ", {});
    append_section(sub, "ImageFrm", image);
    append_section(eri, "Header  ", sub);
    const auto good = inspect_eri_header(eri.data(), eri.size());
    return good.valid && good.width == 32 && good.height == 16 && good.bpp == 24 &&
           good.transform_type == 3 && !inspect_eri_header(eri.data(), eri.size() - 1).valid;
}

bool test_local(const std::filesystem::path& dir) {
    const auto archive = dir / "test.noa";
    {
        std::ofstream stream(archive, std::ios::binary);
        stream.write(reinterpret_cast<const char*>(memory_archive.data()),
                     static_cast<std::streamsize>(memory_archive.size()));
        if (!stream) return false;
    }
    if (!check_archive(archive.string())) return false;
    {
        NoaArchive short_archive;
        std::string error;
        std::filesystem::resize_file(archive, 64 + 16 + 12);
        if (short_archive.open(archive.string(), &error) || error.empty() || !short_archive.entries().empty())
            return false;
    }

    // This must remain a sparse fixture: Windows requires explicit opt-in.
    const auto large = dir / "large.bin";
    const uint64_t offset = (uint64_t{1} << 31) + 64;
    if (!std::ofstream(large, std::ios::binary).put('A')) return false;
#ifdef _WIN32
    const HANDLE h = ::CreateFileW(large.c_str(), GENERIC_WRITE, 0, nullptr,
                                   OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (h == INVALID_HANDLE_VALUE) return false;
    DWORD ignored = 0;
    const BOOL sparse = ::DeviceIoControl(h, FSCTL_SET_SPARSE, nullptr, 0, nullptr, 0, &ignored, nullptr);
    ::CloseHandle(h);
    if (!sparse) {
        std::cout << "[SKIP] Sparse >2 GiB fixture not supported on this volume\n";
        return true;
    }
#endif
    std::filesystem::resize_file(large, offset + 1);
    {
        std::fstream file(large, std::ios::in | std::ios::out | std::ios::binary);
        file.seekp(static_cast<std::streamoff>(offset));
        file.put('Z');
        if (!file) return false;
    }
    auto f = Reader::open(large.string());
    std::array<uint8_t, 2> b{};
    if (!f || f->length != offset + 1 || !f->seek(offset) || f->read(b.data(), b.size()) != 1 ||
        b[0] != 'Z' || f->read(b.data(), b.size()) != 0 || !f->seek(0) ||
        f->read(nullptr, 1) != 0 || f->read(b.data(), 1) != 1 || b[0] != 'A') {
        return false;
    }
    std::cout << "[PASS] Local Reader sparse-file seek and bounded reads beyond 2 GiB\n";
    return true;
}
} // namespace

int main() {
    Reader::open_virtual = [](const std::string& path) -> Reader::Ptr {
        if (path != memory_path) return {};
        return std::make_unique<MemoryReader>(memory_archive);
    };
    const bool memory_ok = check_archive(std::string(memory_path));
    Reader::open_virtual = nullptr;
    if (!memory_ok || !test_eri()) {
        std::cerr << "[FAIL] Entis virtual Reader or ERI metadata\n";
        return 1;
    }

    const auto nonce = std::chrono::steady_clock::now().time_since_epoch().count();
    const auto dir = std::filesystem::temp_directory_path() / ("urgal-test-entis-" + std::to_string(nonce));
    if (!std::filesystem::create_directory(dir)) return 1;
    bool local_ok = false;
    try {
        local_ok = test_local(dir);
    } catch (const std::exception& e) {
        std::cerr << e.what() << '\n';
    }
    std::filesystem::remove_all(dir);
    if (!local_ok) {
        std::cerr << "[FAIL] Entis local archive or Reader offset\n";
        return 1;
    }
    std::cout << "[PASS] NOA local and virtual Reader, file bounds, and ERI metadata checks\n";
    return 0;
}
