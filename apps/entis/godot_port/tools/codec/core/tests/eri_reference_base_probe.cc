// SPDX-License-Identifier: GPL-3.0-or-later
// Compare the public codec consumer against the independently generated SDK rasters.
#include "still_audio.h"

#include <algorithm>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <iterator>
#include <limits>
#include <string>
#include <vector>

#define CHECK(condition) do { if (!(condition)) { \
    std::cerr << __LINE__ << ": " << #condition << '\n'; std::abort(); \
} } while (false)

namespace {
using namespace yzk::codec;
using Bytes = std::vector<std::uint8_t>;
constexpr std::size_t width = 17, height = 13, row = width * 4, padded_stride = row + 20;

Bytes read(const std::filesystem::path &path) {
    std::ifstream in(path, std::ios::binary);
    CHECK(in && std::filesystem::file_size(path) <= 65536);
    return {std::istreambuf_iterator<char>(in), {}};
}

ByteView view(const Bytes &bytes) { return {bytes.data(), bytes.size()}; }

Bytes from_bgr(const Bytes &bytes, bool rgba, std::size_t stride, std::size_t rows = height) {
    const unsigned components = rgba ? 4 : 3;
    CHECK(bytes.size() == width * rows * components);
    Bytes image(stride * rows, 0x93);
    for (std::size_t y = 0; y < rows; ++y)
        for (std::size_t x = 0; x < width; ++x) {
            const auto p = (y * width + x) * components;
            const auto q = y * stride + x * 4;
            image[q] = bytes[p + 2];
            image[q + 1] = bytes[p + 1];
            image[q + 2] = bytes[p];
            image[q + 3] = rgba ? bytes[p + 3] : 255;
        }
    return image;
}

struct Sink {
    Bytes pixels;
    unsigned calls = 0;
};

std::uint8_t *copy_sink(void *state, std::size_t bytes) {
    auto &sink = *static_cast<Sink *>(state);
    ++sink.calls;
    sink.pixels.assign(bytes, 0);
    return sink.pixels.data();
}

void verify(const std::filesystem::path &folder, bool rgba) {
    const std::string prefix = rgba ? "rgba-" : "rgb-";
    const std::string extension = rgba ? ".bgra" : ".bgr";
    const auto file = [&](const char *name, const std::string &suffix) {
        return read(folder / (prefix + name + suffix));
    };
    auto encoded = file("delta", ".eri");
    const auto encoded_original = encoded;
    auto base_pixels = from_bgr(file("base", extension), rgba, padded_stride);
    const auto base_original = base_pixels;
    const auto expected = from_bgr(file("composed", extension), rgba, row);
    const auto format = rgba ? EriReferenceFormat::rgba : EriReferenceFormat::opaque_rgb;
    EriReferenceRaster base{view(base_pixels), width, height, padded_stride, format};

    // Standalone still reads the unchanged delta even with a same-directory
    // base, proving the explicit method isn't an ambient filename resolver.
    Sink output;
    const auto independent = decode_eri(view(encoded), {copy_sink, &output});
    CHECK(independent && independent.value.width == width && independent.value.height == height);
    CHECK(output.pixels == from_bgr(file("delta", extension), rgba, row));
    CHECK(output.pixels != expected);

    for (int i = 0; i < 3; ++i) {
        output.calls = 0;
        const auto result = decode_eri_with_reference(view(encoded), base, {copy_sink, &output});
        CHECK(result && result.value.width == width && result.value.height == height);
        CHECK(output.calls == 1 && output.pixels == expected);
        CHECK(base_pixels == base_original && encoded == encoded_original);
    }

    output.calls = 0;
    auto wrong = base;
    wrong.width -= 1;
    CHECK(decode_eri_with_reference(view(encoded), wrong, {copy_sink, &output}).status.code == ErrorCode::invalid_input);
    wrong = base;
    wrong.format = rgba ? EriReferenceFormat::opaque_rgb : EriReferenceFormat::rgba;
    CHECK(decode_eri_with_reference(view(encoded), wrong, {copy_sink, &output}).status.code == ErrorCode::invalid_input);
    wrong = base;
    wrong.row_stride = row - 1;
    CHECK(decode_eri_with_reference(view(encoded), wrong, {copy_sink, &output}).status.code == ErrorCode::invalid_input);
    wrong = base;
    wrong.row_stride = std::numeric_limits<std::size_t>::max();
    CHECK(decode_eri_with_reference(view(encoded), wrong, {copy_sink, &output}).status.code == ErrorCode::exhausted);
    wrong = base;
    wrong.rgba.size -= 1;
    CHECK(decode_eri_with_reference(view(encoded), wrong, {copy_sink, &output}).status.code == ErrorCode::invalid_input);
    if (!rgba) {
        base_pixels[3] = 61;
        CHECK(decode_eri_with_reference(view(encoded), base, {copy_sink, &output}).status.code == ErrorCode::invalid_input);
        base_pixels[3] = 255;
    }
    CHECK(output.calls == 0);

    const auto rejecting = [](void *, std::size_t) -> std::uint8_t * { return nullptr; };
    CHECK(decode_eri_with_reference(view(encoded), base, {rejecting, nullptr}).status.code == ErrorCode::sink_rejected);
    const auto aliasing = [](void *state, std::size_t) -> std::uint8_t * { return static_cast<std::uint8_t *>(state); };
    CHECK(decode_eri_with_reference(view(encoded), base, {aliasing, base_pixels.data() + 1}).status.code == ErrorCode::invalid_input);
    auto input_arena = encoded;
    input_arena.resize(input_arena.size() + row * height);
    const ByteView placed_delta{input_arena.data(), encoded.size()};
    CHECK(decode_eri_with_reference(placed_delta, base, {aliasing, input_arena.data()}).status.code == ErrorCode::invalid_input);
    CHECK(std::equal(encoded.begin(), encoded.end(), input_arena.begin()));
    CHECK(base_pixels == base_original && encoded == encoded_original);
    std::cout << prefix << " full SDK byte parity (standalone delta and explicit composition)\n";
}

void verify_chain(const std::filesystem::path &folder, bool rgba, bool bottom_up) {
    const std::string stem = std::string(rgba ? "rgba-" : "rgb-")
        + (bottom_up ? "bottom-chain" : "top-chain");
    const auto encoded = read(folder / (stem + ".eri"));
    const auto expected = from_bgr(read(folder / (stem + (rgba ? ".bgra" : ".bgr"))),
        rgba, row, 6 * height);
    const auto shape = inspect_eri(view(encoded));
    CHECK(shape && shape.value.width == width && shape.value.height == 6 * height);
    for (int pass = 0; pass < 2; ++pass) {
        Sink output;
        const auto decoded = decode_eri(view(encoded), {copy_sink, &output});
        CHECK(decoded && decoded.value.width == width && decoded.value.height == 6 * height);
        CHECK(output.calls == 1 && output.pixels == expected);
    }
    std::cout << stem << ": six independently decoded SDK frames matched\n";
}
} // namespace

int main(int argc, char **argv) {
    if (argc != 2) {
        std::cerr << "usage: codec_eri_reference_base_probe GENERATED_SDK_WITNESS_DIRECTORY\n";
        return 2;
    }
    verify(argv[1], false);
    verify(argv[1], true);
    for (bool rgba : {false, true})
        for (bool bottom_up : {false, true})
            verify_chain(argv[1], rgba, bottom_up);
}
