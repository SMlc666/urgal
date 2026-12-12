// SPDX-License-Identifier: GPL-3.0-or-later
#include "shading.h"

#include <cstring>
#include <new>
#include <utility>
#include <vector>

namespace yzk::codec {
namespace {

// floor((center + floor((a+b)/2))/2) == floor((2*center+a+b)/4).
// Do not use rounded-up averages (the independent MEI filter uses those).
std::uint8_t sprite_filter(unsigned a, unsigned center, unsigned b) noexcept {
    return static_cast<std::uint8_t>((a + 2 * center + b) >> 2);
}

constexpr std::size_t channels = 4;

void horizontal_row(const std::uint8_t *input, std::uint8_t *output,
    std::size_t stride) noexcept {
    if (stride <= 2 * channels) {
        std::memcpy(output, input, stride);
        return;
    }
    std::memcpy(output, input, channels);
    std::memcpy(output + stride - channels, input + stride - channels, channels);
    for (std::size_t i = channels; i < stride - channels; ++i)
        output[i] = sprite_filter(input[i - channels], input[i], input[i + channels]);
}

void shading_pass(std::uint8_t *image, std::size_t stride, std::size_t height,
    std::uint8_t *rows) noexcept {
    if (height <= 2) {
        // Neither row needs the vertical stencil.
        for (std::size_t y = 0; y < height; ++y, image += stride) {
            horizontal_row(image, rows, stride);
            std::memcpy(image, rows, stride);
        }
        return;
    }

    auto *above = rows;
    auto *middle = rows + stride;
    auto *below = rows + 2 * stride;
    horizontal_row(image, above, stride);
    horizontal_row(image + stride, middle, stride);
    std::memcpy(image, above, stride);
    image += stride;
    for (std::size_t y = 1; y < height - 1; ++y, image += stride) {
        // Read a row before replacing its predecessor. The ring retains all
        // horizontally filtered inputs, including for the overwritten row.
        horizontal_row(image + stride, below, stride);
        for (std::size_t i = 0; i < stride; ++i)
            image[i] = sprite_filter(above[i], middle[i], below[i]);
        std::swap(above, middle);
        std::swap(middle, below);
    }
    std::memcpy(image, middle, stride);
}

} // namespace

Status build_shading_levels(ByteView rgba,
    std::int64_t width, std::int64_t height, ShadingSink sink, void *state) noexcept
try {
    if (rgba.data == nullptr || sink == nullptr
        || width <= 0 || height <= 0 || width > 8192 || height > 8192
        || width * height > 33554432 || rgba.size != static_cast<std::size_t>(width * height * 4))
        return {ErrorCode::invalid_input, "Shading dimensions, input bytes, or output sink are invalid."};

    const auto sink_error = Status{ErrorCode::sink_rejected, "Shading output sink rejected a level."};
    if (width <= 2 && height <= 2) {
        // Neither stencil can affect the image. Preserve the initial source
        // snapshot without allocating a working image or a row buffer.
        std::uint8_t current[2 * 2 * channels];
        std::memcpy(current, rgba.data, rgba.size);
        if (!sink(state, rgba.data, rgba.size))
            return sink_error;
        for (int level = 0; level < 4; ++level) {
            if (!sink(state, current, rgba.size))
                return sink_error;
        }
        return {};
    }

    const auto stride = static_cast<std::size_t>(width) * channels;
    const auto rows = static_cast<std::size_t>(height);
    std::vector<std::uint8_t> current(rgba.data, rgba.data + rgba.size);
    if (!sink(state, rgba.data, rgba.size))
        return sink_error;
    std::vector<std::uint8_t> horizontal(stride * (rows <= 2 ? 1 : 3));
    for (int level = 0; level < 4; ++level) {
        for (int pass = 0; pass < 16; ++pass)
            shading_pass(current.data(), stride, rows, horizontal.data());
        if (!sink(state, current.data(), current.size()))
            return sink_error;
    }
    return {};
} catch (const std::bad_alloc &) {
    return {ErrorCode::allocation_failure, "Cannot allocate the shading working buffers."};
} catch (...) {
    return {ErrorCode::internal_error, "Shading level generation failed."};
}

} // namespace yzk::codec
