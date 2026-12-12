// SPDX-License-Identifier: GPL-3.0-or-later
#include "erisan.h"
#include "codec_limits.h"

#include "../erisan_literal_encoder.h"
#include "dec/entis/common/erisan_decoder.h"

#include <cstring>
#include <new>

namespace yzk::codec {

Result<std::vector<std::uint8_t>> encode_native_context(ByteView input) noexcept try {
    return {yzk::encode_erisan_literals(input.data, input.size), {}};
} catch (const std::bad_alloc &) {
    return {{}, {ErrorCode::allocation_failure,
        "Native context ERISA-N encoding failed or input exceeds its bound."}};
} catch (...) {
    return {{}, {ErrorCode::invalid_input,
        "Native context ERISA-N encoding failed or input exceeds its bound."}};
}

Status validate_erisan_buffers(ByteView input, std::size_t output_size,
    ErisanMode mode) noexcept {
    constexpr std::size_t context_limit = 8U * 1024U * 1024U;
    const bool context = mode == ErisanMode::native_context;
    const auto input_limit = context ? context_limit : kMaxCodecInputBytes;
    const auto output_limit = context ? context_limit : kMaxCodecOutputBytes;
    if (!input.data || input.size < 4 || input.size > input_limit
        || output_size == 0 || output_size > output_limit)
        return {ErrorCode::invalid_input, context
            ? "Native context ERISA-N sizes are outside the supported bounds."
            : "ERISAN input or output size is outside the supported bounds."};
    return {};
}

Status decode_erisan_into(ByteView input, MutableByteView output, ErisanMode mode) noexcept {
    const auto checked = validate_erisan_buffers(input, output.size, mode);
    if (!checked) return checked;
    if (!output.data) return {ErrorCode::invalid_input, "ERISAN output destination is missing."};
    const bool context = mode == ErisanMode::native_context;
    const char *failure = context ? "Native context ERISA-N decoding failed."
        : "ERISAN decoding failed; inspect the returned error code.";
    try {
        au::bstr encoded(input.size);
        std::memcpy(encoded.get<char>(), input.data, input.size);
        au::dec::entis::common::ErisaNDecoder decoder;
        decoder.set_input(encoded);
        decoder.reset();
        if (decoder.decode_counted(output.data, output.size) != output.size)
            return {ErrorCode::incomplete_stream, context
                ? "Native context ERISA-N stream ended before its declared output size."
                : "ERISAN stream ended before its declared output size."};
        if (!context) {
            std::uint8_t checksum[4] = {0, 0, 0, 0};
            for (std::size_t i = 0; i < output.size; ++i)
                checksum[i % 4] ^= output.data[i];
            for (std::size_t i = 0; i < 4; ++i)
                if (checksum[i] != input.data[input.size - 4 + i])
                    return {ErrorCode::checksum_mismatch, failure};
        }
        return {};
    } catch (const std::bad_alloc &) {
        return {ErrorCode::allocation_failure, failure};
    } catch (...) {
        return {ErrorCode::internal_error, failure};
    }
}

} // namespace yzk::codec
