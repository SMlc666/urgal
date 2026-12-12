// SPDX-License-Identifier: GPL-3.0-or-later
#include "container.h"
#include "entis_fixture.h"
#include "lot_movie.h"

#include <algorithm>
#include <array>
#include <cstdlib>
#include <iostream>

namespace {

void check(bool condition, const char *expression, int line) {
    if (!condition) {
        std::cerr << "Entis preflight test:" << line << ": " << expression << '\n';
        std::exit(EXIT_FAILURE);
    }
}

#define CHECK(value) check(static_cast<bool>(value), #value, __LINE__)

using yzk::codec::MioDecodeEstimate;
using namespace yzk::codec::test_fixture;

void verify_silent_audio(const MioDecodeEstimate &audio, unsigned chunks, unsigned frames) {
    CHECK(audio.transformation == 0x03020000);
    CHECK(audio.subband_degree == 0);
    CHECK(audio.decoded_audio_bytes == 8 * chunks);
    CHECK(audio.declared_audio_bytes == 8 * chunks);
    CHECK(audio.pcm_ranges.size() == chunks);
    for (const auto &range : audio.pcm_ranges)
        CHECK(range.declared_bytes == 8 && range.padded_bytes == 8);
    CHECK(audio.compressed_chunk_bytes == 2 * chunks);
    CHECK(audio.max_decoded_chunk_bytes == 8);
    CHECK(audio.max_compressed_chunk_bytes == 2);
    CHECK(audio.chunk_count == chunks);
    CHECK(audio.outer_section_count == 2);
    // Header's nested reader sees the following Stream top-level record.
    const auto header_scan_count = frames == 0 ? 2u : 4u;
    CHECK(audio.max_nested_section_count == std::max(header_scan_count, chunks + frames));
}

} // namespace

int main() {
    using namespace yzk::codec;

#if defined(YZK_CODEC_LOT_CORE_API)
    // Every geometry residue is admitted; a real packet must still prove
    // that it carries a complete grid rather than an old half-tile stream.
    for (std::size_t tail = 0; tail < 16; ++tail) {
        CHECK(lot::LotMovie::admits_canvas(48 + tail, 64));
        CHECK(lot::LotMovie::admits_canvas(96, 64 + tail));
        CHECK(lot::LotMovie::admits_canvas(48 + tail, 64 + tail));
    }
    CHECK(lot::LotMovie::admits_canvas(1024, 1024));
    CHECK(!lot::LotMovie::admits_canvas(1025, 288));
#endif

    const auto eri = make_eri();
    const auto image = inspect_eri(view(eri));
    CHECK(image);
    CHECK(image.value.width == 2);
    CHECK(image.value.height == 2);

    for (unsigned chunks : {1u, 2u, 7u}) {
        const auto mio = make_mio(chunks);
        const auto audio = inspect_mio(view(mio));
        CHECK(audio);
        verify_silent_audio(audio.value, chunks, 0);

        const auto mei = make_mei(chunks);
        const auto movie = inspect_mei(view(mei));
        CHECK(movie);
        CHECK(movie.value.width == 16);
        CHECK(movie.value.height == 16);
        CHECK(movie.value.declared_frames == 3);
        CHECK(movie.value.duration_ms == 120);
        CHECK(movie.value.declared_samples == 4 * chunks);
        CHECK(movie.value.channels == 1);
        CHECK(movie.value.sample_rate == 8000);
        CHECK(movie.value.bits_per_sample == 16);
        CHECK(movie.value.frames.size() == 3);
        CHECK(movie.value.metadata_estimate_bytes >= 3 * sizeof(MeiFrameRecord));
        CHECK(movie.value.metadata_estimate_bytes
            == movie.value.frames.capacity() * sizeof(MeiFrameRecord)
                + movie.value.audio_estimate.pcm_ranges.capacity() * sizeof(MioChunkPcmRange));
        verify_silent_audio(movie.value.audio_estimate, chunks, 3);

        constexpr std::array<char, 3> pictures{'I', 'B', 'P'};
        constexpr std::array<unsigned, 3> flags{0, 3, 1};
        constexpr std::array<std::size_t, 3> offsets{288, 329, 372};
        constexpr std::array<std::size_t, 3> payload_sizes{25, 27, 26};
        for (std::size_t i = 0; i < pictures.size(); ++i) {
            const auto &frame = movie.value.frames[i];
            CHECK(frame.record_type == (i == 0 ? "ImageFrm" : "DiffeFrm"));
            CHECK(frame.picture_type == pictures[i]);
            CHECK(frame.offset == offsets[i]);
            CHECK(frame.payload_size == payload_sizes[i]);
            CHECK(frame.payload_size <= mei.size() - frame.offset);
            CHECK(frame.eri_version == 0x28);
            CHECK(frame.operation_flags == flags[i]);
            CHECK(frame.encode_type == 1);
            CHECK(frame.bit_count == 8);
        }
    }
    std::cout << "PASS standalone ERI/MIO/MEI shape, PCM budgets, and bounded I/B/P index offsets\n";
}
