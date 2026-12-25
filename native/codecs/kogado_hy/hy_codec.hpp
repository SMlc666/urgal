#pragma once

#include <cstdint>
#include <cstddef>
#include <string>
#include <vector>

namespace urgal { struct Reader; }

namespace urgal::hy {

struct HyPackEntry {
    std::string name;      // Raw Shift-JIS / ASCII name bytes (trimmed at NUL)
    uint32_t offset = 0;   // Absolute file offset (rel_offset + 16)
    uint32_t usize = 0;    // Uncompressed size
    uint32_t psize = 0;    // Packed size
    uint8_t comp_type = 0; // 0=Raw, 1=Mariel, 2=Cocotte, 3=NotCoding
    uint8_t crc_flag = 0;
    uint16_t crc16 = 0;
    uint64_t filetime = 0;
    std::string filename;  // Qualified v3 name; legacy name/TSV remain unchanged.
};

struct Adp1Result {
    uint32_t sample_rate = 0;
    uint32_t channels = 0;
    uint32_t num_samples = 0;
    std::vector<int16_t> pcm;
};

// Reflected CRC-16 (poly 0x8408, init 0xFFFF) — TCrcCheck
uint16_t crc16(const uint8_t* data, size_t len, uint16_t init = 0xFFFF);

// Cocotte (Adaptive 12-bit Schindler Range Coder + Persistent Inverse MTF + Inverse BWT)
std::vector<uint8_t> cocotte_decode(const uint8_t* src, size_t src_len, size_t expected_size);

// Mariel (32-bit MSB-first Flag-Word LZSS, comp_type == 1)
std::vector<uint8_t> mariel_decode(const uint8_t* src, size_t src_len, size_t expected_size);
std::vector<uint8_t> mariel_encode(const uint8_t* raw, size_t len);

// NotCoding (comp_type == 3, bitwise NOT)
std::vector<uint8_t> not_coding(const uint8_t* src, size_t len);

// Standalone 12-bit Schindler Range Coder (SRSys.sav & SR%02d.sav, no BWT/MTF)
std::vector<uint8_t> range_encode(const uint8_t* data, size_t len);
std::vector<uint8_t> range_decode(const uint8_t* src, size_t src_len, size_t expected_size);

// WAVE_FORMAT_ADPCM (standard coefficients) -> signed little-endian interleaved PCM16.
inline constexpr size_t ms_adpcm_max_input = 32u * 1024u * 1024u;
std::vector<uint8_t> decode_ms_adpcm(const uint8_t* data, size_t len, int64_t block_align, int64_t channels);
// Legacy mono entry point.
std::vector<uint8_t> decode_ms_adpcm_mono(const uint8_t* data, size_t len, int64_t block_align);

// OKI MSM6258 (ADP1) ADPCM -> 16-bit signed PCM
Adp1Result decode_adp1(const uint8_t* data, size_t len);

// HyPack v3 Archive Reader
class HyPackArchive {
public:
    bool open(const std::string& path, std::string* err_out = nullptr);
    bool is_open() const { return !path_.empty() && !entries_.empty(); }
    uint16_t version() const { return version_; }
    uint16_t archive_crc() const { return archive_crc_; }
    const std::vector<HyPackEntry>& entries() const { return entries_; }

    const HyPackEntry* find_entry(const std::string& name) const;
    std::vector<uint8_t> read_entry(const HyPackEntry& entry, bool verify_crc = true, std::string* err_out = nullptr) const;
    std::vector<uint8_t> read_file(const std::string& name, bool verify_crc = true, std::string* err_out = nullptr) const;
    // One opened reader and directory for two ordered names. Returns the
    // first nonempty decoded entry bytes, not necessarily a playable WAV.
    static std::vector<uint8_t> read_first_nonempty(const std::string& path, const std::string& first,
                                                     const std::string& second);
    std::string to_tsv_manifest() const;

private:
    bool read_directory(Reader& reader, std::string* err_out);
    static std::vector<uint8_t> read_payload(Reader& reader, const HyPackEntry& entry, bool verify_crc,
                                             std::string* err_out);
    std::string path_;
    uint16_t version_ = 0;
    uint32_t data_size_ = 0;
    uint16_t archive_crc_ = 0;
    std::vector<HyPackEntry> entries_;
};

} // namespace urgal::hy
