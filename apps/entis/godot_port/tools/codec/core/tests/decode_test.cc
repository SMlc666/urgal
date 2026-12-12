// SPDX-License-Identifier: GPL-3.0-or-later
#include "entis_fixture.h"
#include "erisan.h"
#include "mei_audio.h"
#include "mei_frame.h"
#include "pcm_output.h"
#include "still_audio.h"

#include <algorithm>
#include <array>
#include <cstdlib>
#include <iostream>
#include <string_view>

namespace {

using namespace yzk::codec;
using namespace yzk::codec::test_fixture;

void check(bool condition, const char *expression, int line) {
    if (!condition) {
        std::cerr << "Entis decode test:" << line << ": " << expression << '\n';
        std::exit(EXIT_FAILURE);
    }
}

void require(Status status, const char *expression, int line) {
    if (!status) {
        std::cerr << "Entis decode test:" << line << ": " << expression
                  << ": " << status.message() << '\n';
        std::exit(EXIT_FAILURE);
    }
}

#define CHECK(value) check(static_cast<bool>(value), #value, __LINE__)
#define REQUIRE_OK(status) require((status), #status, __LINE__)

template<std::size_t N>
ByteView byte_view(const std::array<std::uint8_t, N> &bytes) {
    return {bytes.data(), bytes.size()};
}

void check_erisan() {
    constexpr std::string_view text = "archive math is intentionally content-independent\n";
    const Bytes plain(text.begin(), text.end());
    // Frozen output from the pre-extraction A Release literal writer.
    constexpr std::array<std::uint8_t, 56> expected_context{
        0x00, 0x00, 0x61, 0x11, 0x0e, 0x0c, 0x41, 0x1f, 0x88, 0x57, 0x1e, 0x3e,
        0x81, 0xb8, 0xdf, 0xcb, 0x98, 0x9f, 0x1f, 0x28, 0x98, 0xe9, 0x83, 0x1e,
        0x13, 0x12, 0xa2, 0xbd, 0xfb, 0xe8, 0xd1, 0xb8, 0xc0, 0x2c, 0x29, 0x57,
        0x6c, 0xa0, 0x50, 0x30, 0xcd, 0x79, 0x95, 0x86, 0x6e, 0x3f, 0xee, 0x80,
        0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    };
    auto expected_archive = expected_context;
    // The final four bytes are the independent NOA member's XOR footer.
    constexpr std::array<std::uint8_t, 4> archive_checksum{0x31, 0x05, 0x0a, 0x02};
    std::copy(archive_checksum.begin(), archive_checksum.end(), expected_archive.end() - 4);

    const auto encoded = encode_native_context(view(plain));
    REQUIRE_OK(encoded.status);
    CHECK(std::equal(encoded.value.begin(), encoded.value.end(),
        expected_context.begin(), expected_context.end()));

    Bytes decoded(plain.size(), 0xa5);
    REQUIRE_OK(decode_erisan_into(byte_view(expected_context),
        {decoded.data(), decoded.size()}, ErisanMode::native_context));
    CHECK(decoded == plain);
    std::fill(decoded.begin(), decoded.end(), 0x5a);
    REQUIRE_OK(decode_erisan_into(byte_view(expected_archive),
        {decoded.data(), decoded.size()}, ErisanMode::noa_archive));
    CHECK(decoded == plain);

    // Valid writer-generated input with varying lengths and every byte value.
    for (const std::size_t count : {1u, 2u, 8u, 16u, 257u, 4096u}) {
        Bytes source(count);
        for (std::size_t i = 0; i < count; ++i)
            source[i] = static_cast<std::uint8_t>(i * 29u + (i / 7u) * 17u);
        const auto compressed = encode_native_context(view(source));
        REQUIRE_OK(compressed.status);
        decoded.assign(count, 0);
        REQUIRE_OK(decode_erisan_into(view(compressed.value),
            {decoded.data(), decoded.size()}, ErisanMode::native_context));
        CHECK(decoded == source);
    }
}

std::uint8_t *allocate_bytes(void *state, std::size_t size) {
    auto &bytes = *static_cast<Bytes *>(state);
    bytes.assign(size, 0xa5);
    return bytes.data();
}

bool collect_bytes(void *state, ByteView output) {
    auto &bytes = *static_cast<Bytes *>(state);
    if (output.size != 0)
        bytes.insert(bytes.end(), output.data, output.data + output.size);
    return true;
}

void check_pcm_chunk_output() {
    // Two valid decoded PCM chunks: the decoder's aligned output includes
    // nonzero scratch after each declared span. End-only clipping would
    // incorrectly replace both samples of the second chunk.
    const Bytes padded{1, 2, 3, 4, 90, 91, 5, 6, 7, 8, 92, 93};
    const Bytes expected{1, 2, 3, 4, 5, 6, 7, 8};
    MioDecodeEstimate estimate;
    estimate.decoded_audio_bytes = padded.size();
    estimate.declared_audio_bytes = expected.size();
    estimate.pcm_ranges = {{4, 6}, {4, 6}};
    Bytes output;
    REQUIRE_OK(detail::write_declared_pcm(view(padded), estimate, {allocate_bytes, &output}));
    CHECK(output == expected);
}

Bytes solid_rgba(std::size_t pixel_count, std::uint8_t gray) {
    Bytes result(pixel_count * 4, gray);
    for (std::size_t i = 3; i < result.size(); i += 4)
        result[i] = 255;
    return result;
}

void check_eri_and_mio() {
    const auto eri = make_eri();
    Bytes pixels;
    const auto image = decode_eri(view(eri), {allocate_bytes, &pixels});
    REQUIRE_OK(image.status);
    CHECK(image.value.width == 2);
    CHECK(image.value.height == 2);
    CHECK(pixels == solid_rgba(4, 0));

    const auto long_eri = make_eri_large_gamma_block();
    const auto long_image = decode_eri(view(long_eri), {allocate_bytes, &pixels});
    REQUIRE_OK(long_image.status);
    CHECK(long_image.value.width == 256);
    CHECK(long_image.value.height == 256);
    CHECK(pixels == solid_rgba(65536, 0));

    for (const bool full_chroma : {false, true}) {
        const auto still = make_dct_still(full_chroma);
        const auto inspected = inspect_eri(view(still));
        REQUIRE_OK(inspected.status);
        CHECK(inspected.value.width == 16 && inspected.value.height == 16);
        const auto decoded = decode_eri(view(still), {allocate_bytes, &pixels});
        REQUIRE_OK(decoded.status);
        CHECK(decoded.value.width == 16 && decoded.value.height == 16);
        CHECK(pixels == solid_rgba(256, 0));
    }

    for (const auto chunks : {1u, 2u, 7u, 64u}) {
        const auto mio = make_mio(chunks);
        Bytes pcm;
        const auto audio = decode_mio(view(mio), {collect_bytes, &pcm});
        REQUIRE_OK(audio.status);
        CHECK(audio.value.channels == 1);
        CHECK(audio.value.sample_rate == 8000);
        CHECK(audio.value.bits_per_sample == 16);
        CHECK(pcm == Bytes(8 * chunks, 0));
    }
}

void check_unsigned_pcm8() {
    for (const std::uint32_t channels : {1u, 2u}) {
        Bytes expected;
        for (unsigned chunk = 0; chunk < 2; ++chunk)
            for (const std::uint8_t sample : {96, 192, 32, 128})
                for (unsigned channel = 0; channel < channels; ++channel)
                    expected.push_back(sample);
        const auto mio = make_mio_pcm8(channels);
        Bytes pcm;
        const auto estimated = inspect_mio(view(mio));
        REQUIRE_OK(estimated.status);
        CHECK(estimated.value.pcm_bytes_per_sample == 1);
        CHECK(estimated.value.declared_audio_bytes == expected.size());
        CHECK(estimated.value.decoded_audio_bytes == expected.size());
        const auto audio = decode_mio_into(view(mio), {allocate_bytes, &pcm});
        REQUIRE_OK(audio.status);
        CHECK(audio.value.bits_per_sample == 8);
        CHECK(audio.value.channels == channels);
        CHECK(audio.value.sample_rate == 8000);
        CHECK(pcm == expected);

        const auto mei = make_mei(2, channels);
        const auto index = inspect_mei(view(mei));
        REQUIRE_OK(index.status);
        CHECK(index.value.bits_per_sample == 8);
        CHECK(index.value.channels == channels);
        REQUIRE_OK(decode_mei_audio_into(view(mei), {allocate_bytes, &pcm}));
        CHECK(pcm == expected);
    }
}

ByteView payload_for(const Bytes &source, const MeiFrameRecord &record) {
    CHECK(record.offset <= source.size());
    CHECK(record.payload_size <= source.size() - record.offset);
    return {source.data() + record.offset, record.payload_size};
}

void check_zero_residual(const DecodedMeiFrame &frame) {
    CHECK(frame.entropy_decoded);
    CHECK(frame.coefficients.size() == 384); // Six 8x8 blocks in one macroblock.
    CHECK(std::all_of(frame.coefficients.begin(), frame.coefficients.end(),
        [](std::int8_t coefficient) { return coefficient == 0; }));
    CHECK(frame.minimum_luma == 0);
    CHECK(frame.maximum_luma == 0);
}

void check_video_only_mei() {
    const auto movie_bytes = make_mei(0, 0, false);
    const auto inspected = inspect_mei(view(movie_bytes));
    REQUIRE_OK(inspected.status);
    const auto &info = inspected.value;
    CHECK(!info.has_audio());
    CHECK(info.channels == 0 && info.declared_samples == 0
        && info.sample_rate == 0 && info.bits_per_sample == 0);
    CHECK(info.audio_estimate.pcm_ranges.empty());
    bool allocated = false;
    bool consumed = false;
    const AllocateOutput allocator{[](void *state, std::size_t) -> std::uint8_t * {
        *static_cast<bool *>(state) = true;
        return nullptr;
    }, &allocated};
    const ConsumeOutput sink{[](void *state, ByteView) {
        *static_cast<bool *>(state) = true;
        return false;
    }, &consumed};
    REQUIRE_OK(decode_mei_audio_into(view(movie_bytes), allocator));
    REQUIRE_OK(decode_mei_audio(view(movie_bytes), sink));
    CHECK(!allocated && !consumed);
    CHECK(info.frames.size() == 3);
    const auto &i = info.frames[0];
    const auto decoded = decode_mei_frame(payload_for(movie_bytes, i), info.width, info.height, i);
    REQUIRE_OK(decoded.status);
    CHECK(decoded.value.rgba == solid_rgba(info.width * info.height, 0));
}

void check_mei_frames() {
    const auto movie_bytes = make_mei();
    const auto index = inspect_mei(view(movie_bytes));
    REQUIRE_OK(index.status);
    const auto &movie = index.value;
    CHECK(movie.frames.size() == 3);
    for (const auto chunks : {1u, 2u, 7u, 64u}) {
        const auto with_soundtrack = make_mei(chunks);
        Bytes pcm;
        CHECK(inspect_mei(view(with_soundtrack)).value.has_audio());
        REQUIRE_OK(decode_mei_audio(view(with_soundtrack), {collect_bytes, &pcm}));
        CHECK(pcm == Bytes(8 * chunks, 0));
    }
    const auto &i = movie.frames[0];
    const auto &b = movie.frames[1];
    const auto &p = movie.frames[2];
    CHECK(i.picture_type == 'I' && b.picture_type == 'B' && p.picture_type == 'P');

    const auto preview = decode_mei_first_frame(payload_for(movie_bytes, i),
        movie.width, movie.height, i);
    const auto first = decode_mei_frame(payload_for(movie_bytes, i), movie.width, movie.height, i);
    REQUIRE_OK(preview.status);
    REQUIRE_OK(first.status);
    const auto pixel_count = movie.width * movie.height;
    for (const auto *decoded : {&preview.value, &first.value}) {
        check_zero_residual(*decoded);
        CHECK(decoded->rgba == solid_rgba(pixel_count, 0));
        // Without filtering, an empty reference means reuse the display pixels.
        CHECK(decoded->reference_rgba.empty());
    }

    const auto previous = solid_rgba(pixel_count, 22);
    const auto next = solid_rgba(pixel_count, 65);
    const auto delta_p = decode_mei_frame(payload_for(movie_bytes, p),
        movie.width, movie.height, p, view(previous));
    const auto delta_b = decode_mei_frame(payload_for(movie_bytes, b),
        movie.width, movie.height, b, view(previous), view(next));
    REQUIRE_OK(delta_p.status);
    REQUIRE_OK(delta_b.status);
    check_zero_residual(delta_p.value);
    check_zero_residual(delta_b.value);
    CHECK(delta_p.value.rgba == previous);
    CHECK(delta_b.value.rgba == solid_rgba(pixel_count, 44)); // Rounded mean.
    CHECK(delta_p.value.reference_rgba.empty());
    CHECK(delta_b.value.reference_rgba.empty());

    // A legal, non-flat RGBA predictor exercises the distinct unfiltered
    // reference and filtered display on the same positive zero-motion P frame.
    constexpr std::uint32_t disable_filter = 0x0400;
    constexpr std::uint32_t force_filter = 0x0800;
    const auto pixel_offset = [&](std::size_t x, std::size_t y) {
        return (y * movie.width + x) * 4;
    };
    auto impulse_reference = solid_rgba(pixel_count, 0);
    std::fill_n(impulse_reference.begin() + pixel_offset(7, 7), 3, 255);
    auto expected_filtered = solid_rgba(pixel_count, 0);
    // A separable center-plus-neighbor average diffuses one white pixel
    // into a 3x3 patch using the verified legacy round-up averages.
    constexpr std::array<std::array<std::uint8_t, 3>, 3> spread{{
        {{16, 32, 16}}, {{32, 64, 32}}, {{16, 32, 16}},
    }};
    for (std::size_t y = 0; y < spread.size(); ++y)
        for (std::size_t x = 0; x < spread[y].size(); ++x)
            std::fill_n(expected_filtered.begin() + pixel_offset(x + 6, y + 6), 3, spread[y][x]);

    const auto filtered = decode_mei_frame(payload_for(movie_bytes, p),
        movie.width, movie.height, p, view(impulse_reference), {}, force_filter);
    REQUIRE_OK(filtered.status);
    check_zero_residual(filtered.value);
    CHECK(filtered.value.rgba == expected_filtered);
    CHECK(filtered.value.reference_rgba == impulse_reference);
    CHECK(filtered.value.reference_rgba != filtered.value.rgba);
    for (const auto flags : {0u, disable_filter, disable_filter | force_filter}) {
        const auto unfiltered = decode_mei_frame(payload_for(movie_bytes, p),
            movie.width, movie.height, p, view(impulse_reference), {}, flags);
        REQUIRE_OK(unfiltered.status);
        check_zero_residual(unfiltered.value);
        CHECK(unfiltered.value.rgba == impulse_reference);
        CHECK(unfiltered.value.reference_rgba.empty());
    }
}

} // namespace

int main() {
    check_erisan();
    check_pcm_chunk_output();
    check_eri_and_mio();
    check_unsigned_pcm8();
    check_mei_frames();
    check_video_only_mei();
    std::cout << "PASS standalone ERISA-N context and NOA byte parity, ERI RGBA, MIO PCM, and MEI PCM and I/B/P pixels/references\n";
}
