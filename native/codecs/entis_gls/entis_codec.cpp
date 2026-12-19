#include "entis_codec.hpp"
#include "../../include/urgal_manifest.hpp"
#include "../../include/urgal_reader.hpp"

#include <algorithm>
#include <cstring>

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
    file_size_ = 0;
    if (err_out) err_out->clear();
    const auto fail = [err_out](const char* error) {
        if (err_out) *err_out = error;
        return false;
    };

    auto f = Reader::open(path);
    if (!f) return fail("Failed to open NOA archive");

    uint8_t hdr[64]{};
    constexpr char marker[] = "ERISA-Archive file";
    if (f->read(hdr, sizeof(hdr)) != sizeof(hdr) || !is_entis_magic(hdr, sizeof(hdr)) ||
        read_u32_le(hdr + 8) != 0x02000400u || std::memcmp(hdr + 16, marker, sizeof(marker) - 1) != 0) {
        return fail("Invalid Entis NOA header");
    }

    std::vector<NoaEntryInfo> entries;
    const uint64_t file_size = f->length;
    constexpr uint64_t max_directory_size = 32u * 1024u * 1024u;
    constexpr size_t max_variable_field = 1024u * 1024u;
    constexpr size_t min_entry_size = 40;
    // Entis uses offsets relative to the DirEntry section, including its header.
    for (uint64_t pos = sizeof(hdr); pos < file_size;) {
        uint8_t sec[16]{};
        if (file_size - pos < sizeof(sec) || !f->seek(pos) || f->read(sec, sizeof(sec)) != sizeof(sec))
            return fail("Truncated NOA section header");
        const uint64_t section_data = pos + sizeof(sec);
        const uint64_t section_size = read_u64_le(sec + 8);
        if (section_size > file_size - section_data) return fail("NOA section outside archive");
        if (std::memcmp(sec, "DirEntry", 8) != 0) {
            pos = section_data + section_size;
            continue;
        }
        if (section_size < 4 || section_size > max_directory_size)
            return fail("Invalid NOA directory size");
        std::vector<uint8_t> directory(static_cast<size_t>(section_size));
        if (f->read(directory.data(), directory.size()) != directory.size())
            return fail("Truncated NOA directory");
        const uint32_t count = read_u32_le(directory.data());
        if (count > (directory.size() - 4) / min_entry_size)
            return fail("Invalid NOA directory entry count");

        size_t cursor = 4;
        entries.reserve(count);
        for (uint32_t i = 0; i < count; ++i) {
            if (directory.size() - cursor < min_entry_size)
                return fail("Truncated NOA directory entry");
            const uint8_t* entry = directory.data() + cursor;
            NoaEntryInfo info;
            info.size = read_u64_le(entry);
            info.attribute = read_u32_le(entry + 8);
            info.enc_type = read_u32_le(entry + 12);
            const uint64_t offset = read_u64_le(entry + 16);
            const uint32_t extra = read_u32_le(entry + 32);
            cursor += 36;
            if (extra > max_variable_field) return fail("Invalid NOA directory metadata length");
            if (info.attribute & 0x70) {
                if (extra > directory.size() - cursor - 4) return fail("Truncated NOA directory metadata");
                cursor += extra;
            }
            const uint32_t name_length = read_u32_le(directory.data() + cursor);
            cursor += 4;
            if (name_length > max_variable_field || name_length > directory.size() - cursor)
                return fail("Invalid NOA directory name length");
            const bool control = info.attribute == 0x20 || info.attribute == 0x40;
            const bool is_directory = info.attribute == 0x10;
            if (!control) {
                if (offset > file_size - pos) return fail("NOA directory entry outside archive");
                info.offset = pos + offset;
                if (!is_directory && (file_size - info.offset < 16 ||
                    (info.enc_type == 0 && info.size > file_size - info.offset - 16))) {
                    return fail("NOA file entry outside archive");
                }
                const char* name = reinterpret_cast<const char*>(directory.data() + cursor);
                const auto* terminator = static_cast<const char*>(std::memchr(name, 0, name_length));
                info.name.assign(name, terminator ? static_cast<size_t>(terminator - name) : name_length);
                entries.push_back(std::move(info));
            }
            cursor += name_length;
        }
        break; // The index precedes filedata; payload headers are checked as read.
    }

    entries_ = std::move(entries);
    path_ = path;
    file_size_ = file_size;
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
        if (e.name != name && to_lower(e.name) != target) continue;
        constexpr uint64_t max_entry_size = 128u * 1024u * 1024u;
        if (e.attribute == 0x10 || e.size > max_entry_size) return {};
        auto f = Reader::open(path_);
        if (!f || f->length != file_size_ || e.offset > f->length) return {};
        uint8_t sec[16]{};
        if (f->length - e.offset < sizeof(sec) || !f->seek(e.offset) ||
            f->read(sec, sizeof(sec)) != sizeof(sec) || std::memcmp(sec, "filedata", 8) != 0) {
            return {};
        }
        const auto stored_size = read_u64_le(sec + 8);
        if (stored_size > max_entry_size || stored_size > f->length - e.offset - sizeof(sec) ||
            (e.enc_type == 0 && e.size > stored_size)) {
            return {};
        }
        // Raw reads never apply a decoder. Uncompressed entries may have padding.
        std::vector<uint8_t> out(static_cast<size_t>(e.enc_type == 0 ? e.size : stored_size));
        if (f->read(out.data(), out.size()) != out.size()) return {};
        return out;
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
    while (len - pos >= 16) {
        const uint8_t* sec = data + pos;
        const uint64_t sec_len = read_u64_le(sec + 8);
        const size_t section_data = pos + 16;
        if (sec_len > len - section_data) return info;
        const size_t sec_end = section_data + static_cast<size_t>(sec_len);
        if (std::memcmp(sec, "Header  ", 8) == 0) {
            size_t sub = section_data;
            while (sec_end - sub >= 16) {
                const uint64_t sub_len = read_u64_le(data + sub + 8);
                const size_t sub_data = sub + 16;
                if (sub_len > sec_end - sub_data) return info;
                if (std::memcmp(data + sub, "ImageFrm", 8) == 0) {
                    if (sub_len < 28) return info;
                    const uint8_t* f = data + sub_data;
                    info.format_type = read_u32_le(f + 4);
                    info.width = read_u32_le(f + 8);
                    const uint32_t signed_height = read_u32_le(f + 12);
                    info.height = (signed_height & 0x80000000u) ? 0u - signed_height : signed_height;
                    info.bpp = read_u32_le(f + 16);
                    info.transform_type = read_u32_le(f + 24);
                    info.valid = (info.width > 0 && info.width <= 0x7fffffffu &&
                                  info.height > 0 && info.height <= 0x7fffffffu);
                    return info;
                }
                sub = sub_data + static_cast<size_t>(sub_len);
            }
            if (sub != sec_end) return info;
        }
        pos = sec_end;
    }
    return info;
}

} // namespace urgal::entis
