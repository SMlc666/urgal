// The original first-L optical test needs three authored reference bitmaps.
// Use the maintained HyPack decoder and a caller-owned process buffer, not
// a subprocess that writes the original pixels to stdout or the filesystem.
#include "hy_codec.hpp"

#include <array>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <vector>

#ifdef _WIN32
#define HY_OPTICS_EXPORT __declspec(dllexport)
#else
#define HY_OPTICS_EXPORT __attribute__((visibility("default")))
#endif

extern "C" HY_OPTICS_EXPORT int UrgalHyFirstLRefs(
    const char* pack_path, std::uint8_t* output, std::size_t length) noexcept {
    static constexpr std::array names{"SongAlphabet.bmp", "SongNote.bmp", "SongSheet.bmp"};
    static constexpr std::array<std::size_t, 3> sizes{56084, 53912, 262856};
    if (!pack_path || !output || length != sizes[0] + sizes[1] + sizes[2]) return 0;
    try {
        urgal::hy::HyPackArchive archive;
        if (!archive.open(pack_path) || archive.version() != 0x0300) return 0;
        std::array<std::vector<std::uint8_t>, 3> images;
        for (std::size_t i = 0; i < images.size(); ++i) {
            const auto* entry = archive.find_entry(names[i]);
            if (!entry || entry->filename != names[i] || entry->usize != sizes[i] || !entry->crc_flag)
                return 0;
            images[i] = archive.read_entry(*entry, true);
            if (images[i].size() != sizes[i]) return 0;
        }
        for (const auto& image : images) {
            std::memcpy(output, image.data(), image.size());
            output += image.size();
        }
        return 1;
    } catch (...) {
        return 0;
    }
}

// Separately optional, never extends the original three-BMP ABI. Python
// independently verifies the returned raw clef digest and the bitmap layout.
extern "C" HY_OPTICS_EXPORT std::size_t UrgalHyFirstLClef(
    const char* pack_path, std::uint8_t* output, std::size_t capacity) noexcept {
    constexpr std::size_t limit = 64 * 1024;
    if (!pack_path || !output || capacity == 0 || capacity > limit) return 0;
    try {
        urgal::hy::HyPackArchive archive;
        if (!archive.open(pack_path) || archive.version() != 0x0300) return 0;
        const urgal::hy::HyPackEntry* entry = nullptr;
        for (const auto& item : archive.entries()) {
            if (item.filename != "SongGclef.bmp") continue;
            if (entry) return 0; // No ambiguous exact entry.
            entry = &item;
        }
        if (!entry || !entry->crc_flag || entry->usize == 0 || entry->usize > capacity ||
            entry->psize == 0 || entry->psize > limit) {
            return 0;
        }
        auto data = archive.read_entry(*entry, true);
        const auto length = data.size() == entry->usize ? data.size() : 0;
        if (length) std::memcpy(output, data.data(), length);
        for (auto& byte : data) static_cast<volatile std::uint8_t&>(byte) = 0;
        return length;
    } catch (...) {
        return 0;
    }
}
