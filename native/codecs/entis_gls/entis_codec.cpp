#include "entis_codec.hpp"
#include "../../include/urgal_manifest.hpp"

#include <algorithm>
#include <cstring>
#include <fstream>

namespace urgal::entis {

namespace {

constexpr uint32_t read_u32_le(const uint8_t* p) {
    return static_cast<uint32_t>(p[0]) |
           (static_cast<uint32_t>(p[1]) << 8) |
           (static_cast<uint32_t>(p[2]) << 16) |
           (static_cast<uint32_t>(p[3]) << 24);
}

constexpr uint64_t read_u64_le(const uint8_t* p) {
    return static_cast<uint64_t>(read_u32_le(p)) |
           (static_cast<uint64_t>(read_u32_le(p + 4)) << 32);
}

std::string to_lower(std::string s) {
    for (char& c : s) {
        if (c >= 'A' && c <= 'Z') c = static_cast<char>(c - 'A' + 'a');
    }
    return s;
}

} // namespace

bool is_entis_magic(const uint8_t* data, size_t len) {
    static constexpr uint8_t ENTIS_MAGIC[8] = {'E', 'n', 't', 'i', 's', 0x1A, 0x00, 0x00};
    return data && len >= 8 && std::memcmp(data, ENTIS_MAGIC, 8) == 0;
}

bool NoaArchive::open(const std::string& path, std::string* err_out) {
    entries_.clear();
    path_.clear();

    std::ifstream f(path, std::ios::binary);
    if (!f) {
        if (err_out) *err_out = "Failed to open NOA archive: " + path;
        return false;
    }

    uint8_t hdr[64]{};
    f.read(reinterpret_cast<char*>(hdr), 64);
    if (f.gcount() < 64 || !is_entis_magic(hdr, 64)) {
        if (err_out) *err_out = "Invalid Entis NOA magic";
        return false;
    }

    // Standard Entis 64-byte file header + chunked sections ("DirEntry", "filedata")
    uint64_t pos = 64;
    f.seekg(0, std::ios::end);
    const uint64_t file_size = static_cast<uint64_t>(f.tellg());

    while (pos + 16 <= file_size) {
        f.seekg(static_cast<std::streamoff>(pos), std::ios::beg);
        uint8_t sec_hdr[16]{};
        f.read(reinterpret_cast<char*>(sec_hdr), 16);
        if (f.gcount() != 16) break;

        uint64_t sec_len = read_u64_le(sec_hdr + 8);
        if (std::memcmp(sec_hdr, "DirEntry", 8) == 0) {
            std::vector<uint8_t> dir_buf(static_cast<size_t>(std::min<uint64_t>(sec_len, 32ull * 1024 * 1024)));
            f.read(reinterpret_cast<char*>(dir_buf.data()), static_cast<std::streamsize>(dir_buf.size()));
            if (dir_buf.size() >= 4) {
                uint32_t count = read_u32_le(dir_buf.data());
                size_t p = 4;
                for (uint32_t i = 0; i < count && p + 40 <= dir_buf.size(); ++i) {
                    NoaEntryInfo info;
                    info.size = read_u64_le(dir_buf.data() + p);
                    info.attribute = read_u32_le(dir_buf.data() + p + 8);
                    info.enc_type = read_u32_le(dir_buf.data() + p + 12);
                    info.offset = read_u64_le(dir_buf.data() + p + 16);
                    // Skip timestamps (16 bytes) -> name length at +40
                    if (p + 44 > dir_buf.size()) break;
                    uint32_t name_len = read_u32_le(dir_buf.data() + p + 40);
                    p += 44;
                    if (p + name_len > dir_buf.size()) break;
                    info.name.assign(reinterpret_cast<const char*>(dir_buf.data() + p), name_len);
                    while (!info.name.empty() && info.name.back() == '\0') info.name.pop_back();
                    p += name_len;
                    // Optional extra metadata length
                    if (p + 4 <= dir_buf.size()) {
                        uint32_t extra = read_u32_le(dir_buf.data() + p);
                        p += 4 + extra;
                    }
                    entries_.push_back(std::move(info));
                }
            }
            break;
        }
        if (sec_len == 0 || pos + 16 + sec_len <= pos) break;
        pos += 16 + sec_len;
    }

    path_ = path;
    return true;
}

std::string NoaArchive::to_tsv_manifest() const {
    std::string output;
    for (const auto& e : entries_) {
        output.append(e.name);
        append_tsv_uint(output, e.offset);
        append_tsv_uint(output, e.size);
        append_tsv_uint(output, e.attribute);
        append_tsv_uint(output, e.enc_type);
        output.push_back('\n');
    }
    return output;
}

std::vector<uint8_t> NoaArchive::read_raw_entry(const std::string& name) const {
    if (path_.empty()) return {};
    const std::string target = to_lower(name);
    for (const auto& e : entries_) {
        if (e.name == name || to_lower(e.name) == target) {
            std::ifstream f(path_, std::ios::binary);
            if (!f) return {};
            std::vector<uint8_t> out(static_cast<size_t>(e.size));
            f.seekg(static_cast<std::streamoff>(e.offset), std::ios::beg);
            f.read(reinterpret_cast<char*>(out.data()), static_cast<std::streamsize>(out.size()));
            out.resize(static_cast<size_t>(f.gcount()));
            return out;
        }
    }
    return {};
}

EriHeaderInfo inspect_eri_header(const uint8_t* data, size_t len) {
    EriHeaderInfo info;
    if (!is_entis_magic(data, len) || len < 64) {
        return info;
    }
    info.description.assign(reinterpret_cast<const char*>(data + 16), 48);
    while (!info.description.empty() && info.description.back() == '\0') {
        info.description.pop_back();
    }

    size_t pos = 64;
    while (pos + 16 <= len) {
        const uint8_t* sec = data + pos;
        uint64_t sec_len = read_u64_le(sec + 8);
        if (std::memcmp(sec, "Header  ", 8) == 0 && pos + 16 + sec_len <= len) {
            size_t sub = pos + 16;
            size_t sub_end = sub + static_cast<size_t>(sec_len);
            while (sub + 16 <= sub_end) {
                uint64_t sub_len = read_u64_le(data + sub + 8);
                if (std::memcmp(data + sub, "ImageFrm", 8) == 0 && sub_len >= 28 && sub + 16 + 28 <= sub_end) {
                    const uint8_t* f = data + sub + 16;
                    info.format_type = read_u32_le(f + 4);
                    info.width = read_u32_le(f + 8);
                    info.height = static_cast<uint32_t>(std::abs(static_cast<int32_t>(read_u32_le(f + 12))));
                    info.bpp = read_u32_le(f + 16);
                    info.transform_type = read_u32_le(f + 24);
                    info.valid = (info.width > 0 && info.height > 0);
                    return info;
                }
                if (sub_len == 0) break;
                sub += 16 + static_cast<size_t>(sub_len);
            }
        }
        if (sec_len == 0) break;
        pos += 16 + static_cast<size_t>(sec_len);
    }
    return info;
}

} // namespace urgal::entis
