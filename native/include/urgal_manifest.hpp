#pragma once

#include <charconv>
#include <cstdint>
#include <limits>
#include <string>

namespace urgal {

// Archive manifests are an ASCII wire format. Avoid locale-sensitive stream
// facets: Godot can load extensions with different C++ runtimes together.
inline void append_tsv_uint(std::string& output, std::uint64_t value) {
    char digits[std::numeric_limits<std::uint64_t>::digits10 + 1];
    const auto converted = std::to_chars(digits, digits + sizeof(digits), value);
    output.push_back('\t');
    output.append(digits, converted.ptr);
}

} // namespace urgal
