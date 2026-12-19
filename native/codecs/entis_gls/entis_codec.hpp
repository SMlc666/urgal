#pragma once

#include <cstdint>
#include <cstddef>
#include <string>
#include <vector>

namespace urgal::entis {

struct NoaEntryInfo {
    std::string name;
    uint64_t size = 0;
    uint64_t offset = 0;
    uint32_t attribute = 0;
    uint32_t enc_type = 0;
};

struct EriHeaderInfo {
    bool valid = false;
    uint32_t width = 0;
    uint32_t height = 0;
    uint32_t bpp = 0;
    uint32_t format_type = 0;
    uint32_t transform_type = 0;
    std::string description;
};

// Inspect NOA/Entis archive header & directory entries
class NoaArchive {
public:
    bool open(const std::string& path, std::string* err_out = nullptr);
    const std::vector<NoaEntryInfo>& entries() const { return entries_; }
    std::string to_tsv_manifest() const;
    std::vector<uint8_t> read_raw_entry(const std::string& name) const;

private:
    std::string path_;
    uint64_t file_size_ = 0;
    std::vector<NoaEntryInfo> entries_;
};

// Parse Entis ERI/ERISACode image header metadata
EriHeaderInfo inspect_eri_header(const uint8_t* data, size_t len);

// Detect Entis magic ("Entis\x1a\x00\x00")
bool is_entis_magic(const uint8_t* data, size_t len);

} // namespace urgal::entis
