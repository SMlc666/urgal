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
