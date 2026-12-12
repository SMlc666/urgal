// SPDX-License-Identifier: GPL-3.0-or-later
#include "still_audio.h"
#include "codec_limits.h"
#include "mei_frame.h"
#include "pcm_output.h"
#include "vendor/arc_memory.h"

#include "dec/entis/eri_image_decoder.h"
#include "dec/entis/common/gamma_decoder.h"
#include "dec/entis/image/lossless.h"
#include "dec/entis/mio_audio_decoder.h"
#include "io/file.h"
#include "logger.h"
#include "res/audio.h"
#include "res/image.h"

#include <cstring>
#include <new>

namespace yzk::codec {

Result<EriDecodeShape> decode_eri(ByteView input, AllocateOutput output) noexcept {
    if (!output.call)
        return {{}, {ErrorCode::invalid_input, "ERI output destination is missing."}};
    const auto preflight = detail::inspect_eri_read_plan(input);
    if (!preflight) return {{}, preflight.status};
    return detail::decode_eri_preflighted(input, preflight.value, output);
}

namespace {

bool overlaps(ByteView input, std::uint8_t *output, std::size_t count) noexcept {
    const auto in = reinterpret_cast<std::uintptr_t>(input.data);
    const auto out = reinterpret_cast<std::uintptr_t>(output);
    return out >= in ? out - in < input.size : in - out < count;
}

// A standalone animation may reference only the previously composed raster
// in this strip; an ImageFrm resets the predictor. No VFS or global state.
Result<EriDecodeShape> decode_eri_chain(ByteView input, const detail::EriReadPlan &plan,
    AllocateOutput output) {
    namespace image = au::dec::entis::image;
    namespace common = au::dec::entis::common;
    image::EriHeader header{};
    header.version = 0x00020100;
    header.transformation = common::Transformation::Lossless;
    header.architecture = common::Architecture::RunLengthGamma;
    header.format_type = image::Colored;
    header.format_flags = static_cast<image::EriFormatFlags>(
        plan.chain_components == 4 ? image::WithAlpha : 0);
    header.width = static_cast<au::u32>(plan.shape.width);
    header.height = static_cast<au::u32>(plan.chain_frame_height);
    header.bit_depth = plan.chain_components * 8;
    header.blocking_degree = 3;
    const std::size_t width = plan.shape.width;
    const std::size_t height = plan.chain_frame_height;
    const std::size_t pixels = width * height;
    const std::size_t frame_bytes = pixels * 4;
    const std::size_t out_bytes = frame_bytes * plan.chain.size();
    auto *destination = output.call(output.state, out_bytes);
    if (!destination)
        return {{}, {ErrorCode::sink_rejected, "Cannot access ERI animation output."}};
    if (overlaps(input, destination, out_bytes))
        return {{}, {ErrorCode::invalid_input, "ERI animation output aliases its input."}};
    for (std::size_t frame = 0; frame < plan.chain.size(); ++frame) {
        const auto &record = plan.chain[frame];
        if (record.offset > input.size || record.size > input.size - record.offset
            || (frame == 0 && record.differential))
            return {{}, {ErrorCode::invalid_input, "ERI animation packet is outside its input."}};
        auto packet = vendor::copy_input({input.data + record.offset, record.size});
        common::GammaDecoder decoder;
        decoder.set_input(packet);
        const auto raster = image::decode_lossless_pixel_data(header, decoder);
        if (raster.size() != pixels * plan.chain_components)
            return {{}, {ErrorCode::internal_error, "ERI animation raster differs from its plan."}};
        const auto *src = raster.get<const std::uint8_t>();
        auto *dst = destination + frame * frame_bytes;
        const auto *prior = record.differential ? dst - frame_bytes : nullptr;
        for (std::size_t y = 0; y < height; ++y) {
            const std::size_t row = plan.chain_bottom_up ? height - 1 - y : y;
            for (std::size_t x = 0; x < width; ++x) {
                const std::size_t sample = (row * width + x) * plan.chain_components;
                const std::size_t offset = (y * width + x) * 4;
                for (std::size_t c = 0; c < plan.chain_components; ++c) {
                    dst[offset + c] = static_cast<std::uint8_t>(src[sample + (c < 3 ? 2 - c : 3)]
                        + (prior ? prior[offset + c] : 0));
                }
                if (plan.chain_components == 3)
                    dst[offset + 3] = 255;
            }
        }
    }
    return {plan.shape, {}};
}

Result<EriDecodeShape> decode_eri_preflighted_impl(ByteView input, const detail::EriReadPlan &plan,
    AllocateOutput output, const EriReferenceRaster *base = nullptr) noexcept try {
    if (!output.call || !input.data || input.size == 0)
        return {{}, {ErrorCode::invalid_input, "Validated ERI input or output destination is missing."}};
    if (!plan.chain.empty())
        return decode_eri_chain(input, plan, output);
    if (plan.dct_frame_size != 0) {
        if (plan.dct_frame_offset > input.size || plan.dct_frame_size > input.size - plan.dct_frame_offset)
            return {{}, {ErrorCode::invalid_input, "ERI DCT plan is outside its input."}};
        // The plan is tied to this immutable input. A still is an independent
        // intra image; it does not acquire a movie source or playback state.
        MeiFrameRecord frame;
        frame.payload_size = plan.dct_frame_size;
        frame.chroma = plan.chroma;
        const auto decoded = decode_mei_first_frame(
            {input.data + plan.dct_frame_offset, plan.dct_frame_size},
            plan.shape.width, plan.shape.height, frame);
        if (!decoded) return {{}, decoded.status};
        const auto bytes = plan.shape.width * plan.shape.height * 4;
        if (decoded.value.rgba.size() != bytes)
            return {{}, {ErrorCode::internal_error, "Decoded ERI DCT raster size differs from its preflight."}};
        auto *destination = output.call(output.state, bytes);
        if (!destination)
            return {{}, {ErrorCode::sink_rejected, "Cannot access codec output."}};
        std::memcpy(destination, decoded.value.rgba.data(), bytes);
        return {plan.shape, {}};
    }
    au::io::File file("input.eri", vendor::copy_input(input));
    au::dec::entis::EriImageDecoder decoder;
    au::Logger logger;
    logger.mute();
    const au::res::Image image = decoder.decode(logger, file);
    const EriDecodeShape shape{image.width(), image.height()};
    if (shape.width != plan.shape.width || shape.height != plan.shape.height)
        return {{}, {ErrorCode::invalid_input, "Decoded ERI dimensions are outside the supported bounds."}};
    const std::size_t size = shape.width * shape.height * 4;
    auto *destination = output.call(output.state, size);
    if (!destination)
        return {{}, {ErrorCode::sink_rejected, "Cannot access codec output."}};
    if (base) {
        if (overlaps(input, destination, size) || overlaps(base->rgba, destination, size))
            return {{}, {ErrorCode::invalid_input, "ERI output aliases an input snapshot."}};
        auto pixel = image.begin();
        for (std::size_t y = 0; y < shape.height; ++y) {
            const auto *reference = base->rgba.data + y * base->row_stride;
            for (std::size_t x = 0; x < shape.width; ++x, ++pixel, reference += 4, destination += 4) {
                destination[0] = static_cast<std::uint8_t>(pixel->r + reference[0]);
                destination[1] = static_cast<std::uint8_t>(pixel->g + reference[1]);
                destination[2] = static_cast<std::uint8_t>(pixel->b + reference[2]);
                destination[3] = plan.explicit_reference_components == 4
                    ? static_cast<std::uint8_t>(pixel->a + reference[3]) : 255;
            }
        }
        return {shape, {}};
    }
    std::size_t offset = 0;
    for (const au::res::Pixel &pixel : image) {
        destination[offset++] = pixel.r;
        destination[offset++] = pixel.g;
        destination[offset++] = pixel.b;
        destination[offset++] = pixel.a;
    }
    return {shape, {}};
} catch (const std::bad_alloc &) {
    return {{}, {ErrorCode::allocation_failure, "Cannot allocate codec output."}};
} catch (const std::exception &error) {
    return {{}, {ErrorCode::internal_error, error.what()}};
} catch (...) {
    return {{}, {ErrorCode::internal_error, "Unknown native ERI decoder error."}};
}

} // namespace

Result<EriDecodeShape> detail::decode_eri_preflighted(ByteView input, const EriReadPlan &plan,
    AllocateOutput output) noexcept {
    return decode_eri_preflighted_impl(input, plan, output);
}

Result<EriDecodeShape> decode_eri_with_reference(ByteView delta, EriReferenceRaster base,
    AllocateOutput output) noexcept {
    if (!output.call)
        return {{}, {ErrorCode::invalid_input, "ERI output destination is missing."}};
    const auto inspected = detail::inspect_eri_read_plan(delta);
    if (!inspected) return {{}, inspected.status};
    const auto &plan = inspected.value;
    if (plan.explicit_reference_components == 0)
        return {{}, {ErrorCode::unsupported, "ERI is outside the explicit lossless reference profile."}};

    if (base.format != (plan.explicit_reference_components == 4
            ? EriReferenceFormat::rgba : EriReferenceFormat::opaque_rgb)
        || !base.rgba.data || base.width != plan.shape.width || base.height != plan.shape.height
        || base.row_stride < base.width * 4)
        return {{}, {ErrorCode::invalid_input, "ERI reference layout or format does not match its delta."}};
    if (base.row_stride > kMaxCodecOutputBytes / base.height)
        return {{}, {ErrorCode::exhausted, "ERI reference raster exceeds its size limit."}};
    if (base.rgba.size != base.row_stride * base.height)
        return {{}, {ErrorCode::invalid_input, "ERI reference size does not match its layout."}};

    // Same lossless allowances as the stock Godot bridge, plus one immutable
    // caller-owned snapshot. No temporary composition surface or raster copy.
    constexpr std::uint64_t max_reference_working_bytes = 256ULL * 1024ULL * 1024ULL;
    const std::uint64_t raster_bytes = static_cast<std::uint64_t>(base.width) * base.height * 4;
    const std::uint64_t working_bytes = 3 * static_cast<std::uint64_t>(delta.size) + 3 * raster_bytes
        + plan.lossless_padded_bytes + plan.lossless_scratch_bytes + base.rgba.size;
    if (working_bytes > max_reference_working_bytes)
        return {{}, {ErrorCode::exhausted, "ERI explicit reference decode exceeds its working budget."}};

    if (base.format == EriReferenceFormat::opaque_rgb)
        for (std::size_t y = 0; y < base.height; ++y)
            for (std::size_t x = 0; x < base.width; ++x)
                if (base.rgba.data[y * base.row_stride + x * 4 + 3] != 255)
                    return {{}, {ErrorCode::invalid_input, "ERI RGB reference is not opaque."}};
    return decode_eri_preflighted_impl(delta, plan, output, &base);
}

Result<AudioFormat> decode_mio_into(ByteView input, AllocateOutput output) noexcept try {
    if (!output.call)
        return {{}, {ErrorCode::invalid_input, "MIO output destination is missing."}};
    const auto preflight = inspect_mio(input);
    if (!preflight) return {{}, preflight.status};
    au::io::File file("input.mio", vendor::copy_input(input));
    au::dec::entis::MioAudioDecoder decoder;
    au::Logger logger;
    logger.mute();
    const au::res::Audio audio = decoder.decode(logger, file);
    if (audio.samples.empty() || audio.samples.size() != preflight.value.decoded_audio_bytes
        || audio.channel_count == 0 || audio.channel_count > 8
        || audio.sample_rate < 8000 || audio.sample_rate > 384000
        || audio.bits_per_sample != preflight.value.pcm_bytes_per_sample * 8)
        return {{}, {ErrorCode::invalid_input, "Decoded MIO audio is outside the supported bounds."}};
    const auto written = detail::write_declared_pcm(
        {audio.samples.get<const std::uint8_t>(), audio.samples.size()}, preflight.value, output);
    if (!written) return {{}, written};
    return {{static_cast<std::uint32_t>(audio.channel_count),
        static_cast<std::uint32_t>(audio.sample_rate),
        static_cast<std::uint32_t>(audio.bits_per_sample)}, {}};
} catch (const std::bad_alloc &) {
    return {{}, {ErrorCode::allocation_failure, "Cannot allocate codec output."}};
} catch (const std::exception &error) {
    return {{}, {ErrorCode::internal_error, error.what()}};
} catch (...) {
    return {{}, {ErrorCode::internal_error, "Unknown native MIO decoder error."}};
}

Result<AudioFormat> decode_mio(ByteView input, ConsumeOutput output) noexcept try {
    if (!output.call)
        return {{}, {ErrorCode::invalid_input, "MIO output destination is missing."}};
    detail::StagedPcm staged;
    auto result = decode_mio_into(input, staged.destination());
    if (result && !staged.consume(output))
        return {{}, {ErrorCode::sink_rejected, "MIO output destination rejected the PCM data."}};
    return result;
} catch (const std::bad_alloc &) {
    return {{}, {ErrorCode::allocation_failure, "Cannot allocate codec output."}};
} catch (...) {
    return {{}, {ErrorCode::internal_error, "Unknown native MIO decoder error."}};
}

} // namespace yzk::codec
