// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include "byte_view.h"

#include <cstdint>
#include <initializer_list>
#include <string_view>
#include <vector>

namespace yzk::codec::test_fixture {

using Bytes = std::vector<std::uint8_t>;

inline ByteView view(const Bytes &bytes) {
    return {bytes.data(), bytes.size()};
}

inline void append(Bytes &bytes, const Bytes &suffix) {
    bytes.insert(bytes.end(), suffix.begin(), suffix.end());
}

inline void append_le(Bytes &bytes, std::uint64_t value, unsigned count) {
    for (unsigned i = 0; i < count; ++i)
        bytes.push_back(static_cast<std::uint8_t>(value >> (i * 8)));
}

inline Bytes words(std::initializer_list<std::uint32_t> values) {
    Bytes bytes;
    for (const auto value : values)
        append_le(bytes, value, 4);
    return bytes;
}

inline Bytes section(std::string_view tag, const Bytes &payload) {
    Bytes bytes(tag.begin(), tag.end());
    bytes.resize(8, ' ');
    append_le(bytes, payload.size(), 8);
    append(bytes, payload);
    return bytes;
}

inline Bytes container(std::string_view title, const Bytes &header, const Bytes &stream) {
    Bytes bytes{'E', 'n', 't', 'i', 's', 0x1a, 0, 0, 0, 1, 0, 3, 0, 0, 0, 0};
    bytes.insert(bytes.end(), title.begin(), title.end());
    bytes.resize(64);
    append(bytes, section("Header", header));
    append(bytes, section("Stream", stream));
    return bytes;
}

// A 2x2 Gray8 frame with one all-zero RunLengthGamma block. The
// positive-format fixtures mirror the independent GDExtension smoke and
// intentionally contain no SDK/game bytes.
inline Bytes make_eri() {
    const auto info = section("ImageInf", words({
        0x00020100, 0x03020000, 0xffffffff, 2, 2, 2, 8, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0,
    }));
    return container("Entis Rasterized Image", info,
        section("ImageFrm", {8, 0, 0, 8, 0x28}));
}

// A legal 256x256 Gray8 block, all-zero predictor residuals. The run
// traverses the vendor encoder's alternate >15-bit Gamma code path.
inline Bytes make_eri_large_gamma_block() {
    auto info = section("ImageInf", words({
        0x00020100, 0x03020000, 0xffffffff, 2, 256, 256, 8, 0, 0, 0, 0, 0, 0, 8, 0, 0, 0,
    }));
    Bytes frame{1, 0, 0, 0};
    std::uint8_t octet = 0;
    unsigned count = 0;
    const auto add_bit = [&](bool bit) {
        octet = static_cast<std::uint8_t>(octet * 2 + bit);
        if (++count == 8) {
            frame.push_back(octet);
            octet = 0;
            count = 0;
        }
    };
    add_bit(false); // Reserved.
    add_bit(false); // Starts with a zero run.
    // 65536 = binary 1 with 16 zero suffix bits.
    for (unsigned i = 0; i < 16; ++i) {
        add_bit(true);
        add_bit(false);
    }
    add_bit(false);
    while (count) add_bit(false);
    return container("Entis Rasterized Image", info, section("ImageFrm", frame));
}

inline Bytes sound_info(std::uint32_t chunk_count) {
    return section("SoundInf", words({
        0x00020100, 0x03020000, 0xfffffffc, 1, 8000, 2, 0, 4 * chunk_count, 0, 16,
    }));
}

inline void append_sound_chunks(Bytes &stream, std::uint32_t chunk_count) {
    // Each resettable Huffman chunk represents four silent PCM16 samples.
    const auto chunk = section("SoundStm", {1, 1, 0, 0, 4, 0, 0, 0, 0x00, 0xa8});
    for (std::uint32_t i = 0; i < chunk_count; ++i)
        append(stream, chunk);
}

inline Bytes make_mio(std::uint32_t chunk_count = 2) {
    Bytes stream;
    append_sound_chunks(stream, chunk_count);
    return container("Music Interleaved and Orthogonal", sound_info(chunk_count), stream);
}

inline Bytes sound_info_pcm8(std::uint32_t chunk_count, std::uint32_t channels) {
    return section("SoundInf", words({
        0x00020100, 0x03020000, 0xfffffffc, channels, 8000, 2, 0, 4 * chunk_count, 0, 8,
    }));
}

inline void append_sound_chunks_pcm8(Bytes &stream, std::uint32_t chunk_count,
    std::uint32_t channels) {
    // Every chunk resets its Huffman state and encodes +96 for every
    // sample in each four-sample plane.
    // Tree 0 and tree 96 start empty, so the first two symbols are raw bytes.
    // Tree 96 then uses branch 0 once, then branch 1 for subsequent repeats.
    const auto repeat_bits = static_cast<std::uint8_t>(channels == 1 ? 0x40 : 0x7c);
    const auto chunk = section("SoundStm", {1, 1, 0, 0, 4, 0, 0, 0, 0x60, 0x60, repeat_bits});
    for (std::uint32_t i = 0; i < chunk_count; ++i)
        append(stream, chunk);
}

inline Bytes make_mio_pcm8(std::uint32_t channels, std::uint32_t chunk_count = 2) {
    Bytes stream;
    append_sound_chunks_pcm8(stream, chunk_count, channels);
    return container("Music Interleaved and Orthogonal", sound_info_pcm8(chunk_count, channels), stream);
}

inline Bytes movie_frame(std::uint8_t flags, const Bytes &tail) {
    // Constant Huffman-coded quantization for one 16x16 macroblock,
    // followed by the frame-specific (zero-residual) operation/motion bits.
    Bytes frame{0x28, flags, 1, 8, 0x00, 0xbf};
    frame.insert(frame.end(), 15, 0xff);
    append(frame, tail);
    return frame;
}

inline Bytes make_dct_still(bool full_chroma) {
    // One opaque 16x16 macroblock with zero coefficients. The ERINA
    // coefficient tree starts with a literal zero followed by a Gamma run.
    Bytes tail;
    std::uint8_t octet = 0;
    unsigned used = 0;
    const auto bit = [&](unsigned value) {
        octet = static_cast<std::uint8_t>(octet * 2 + value);
        if (++used == 8) {
            tail.push_back(octet);
            octet = 0;
            used = 0;
        }
    };
    const auto gamma = [&](unsigned value) {
        unsigned leading = 1;
        while (leading * 2 <= value) leading *= 2;
        for (unsigned mask = leading / 2; mask != 0; mask /= 2) {
            bit(1);
            bit((value & mask) != 0);
        }
        bit(0);
    };
    bit(0); // Operations start with a zero run.
    gamma(2);
    for (unsigned i = 0; i < 8; ++i) bit(0);
    gamma(full_chroma ? 768 : 384);
    while (used) bit(0);
    auto header = section("FileHdr", words({0x00020100, 1, 4, 1, 50}));
    append(header, section("ImageInf", words({
        0x00020300, 1, 0xffffffff, 1, 16, 0xfffffff0, 32, 0,
        full_chroma ? 0x00040404u : 0x00040101u, 0, 0, 0, 0, 3, 0, 0, 0,
    })));
    return container("Entis Rasterized Image", header, section("ImageFrm", movie_frame(0, tail)));
}

inline Bytes make_mei(std::uint32_t chunk_count = 2, std::uint32_t pcm8_channels = 0,
    bool with_soundtrack = true) {
    auto headers = section("FileHdr", words({0x00020100, with_soundtrack ? 0u : 1u, 0, 3, 120}));
    append(headers, section("ImageInf", words({
        0x00020200, 1, 0xffffffff, 1, 16, 0xfffffff0, 32, 0, 0x00040101, 0, 0, 0, 0, 3, 0, 0, 0,
    })));
    if (with_soundtrack)
        append(headers, pcm8_channels ? sound_info_pcm8(chunk_count, pcm8_channels) : sound_info(chunk_count));
    auto stream = section("ImageFrm", movie_frame(0, {0x40, 0x0e, 0xaa, 0xa0}));
    append(stream, section("DiffeFrm", movie_frame(3, {0x49, 0x14, 0x00, 0xea, 0xaa, 0x00})));
    append(stream, section("DiffeFrm", movie_frame(1, {0x48, 0x50, 0x03, 0xaa, 0xa8})));
    if (with_soundtrack) {
        if (pcm8_channels)
            append_sound_chunks_pcm8(stream, chunk_count, pcm8_channels);
        else
            append_sound_chunks(stream, chunk_count);
    }
    return container("Moving Entis Image", headers, stream);
}

} // namespace yzk::codec::test_fixture
