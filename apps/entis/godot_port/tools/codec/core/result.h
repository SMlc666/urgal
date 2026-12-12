// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <algorithm>
#include <array>
#include <cstddef>
#include <cstring>

namespace yzk::codec {

enum class ErrorCode {
    ok,
    invalid_input,
    unsupported,
    exhausted,
    incomplete_stream,
    checksum_mismatch,
    sink_rejected,
    allocation_failure,
    internal_error,
};

// Allocation-free so that even failure to allocate can be reported as data.
// Fixed, English diagnostic details are stable within the public adapters;
// callers needing branching logic use ErrorCode, not diagnostic strings.
struct Status {
    ErrorCode code = ErrorCode::ok;

    Status() noexcept = default;
    Status(ErrorCode kind, const char *message) noexcept : code(kind) {
        if (message) {
            const std::size_t size = std::min(std::strlen(message), detail_.size() - 1);
            std::memcpy(detail_.data(), message, size);
        }
    }
    explicit operator bool() const noexcept { return code == ErrorCode::ok; }
    const char *message() const noexcept { return detail_.data(); }

private:
    std::array<char, 256> detail_{};
};

template<class T>
struct Result {
    T value{};
    Status status{};
    explicit operator bool() const noexcept { return static_cast<bool>(status); }
};

} // namespace yzk::codec
