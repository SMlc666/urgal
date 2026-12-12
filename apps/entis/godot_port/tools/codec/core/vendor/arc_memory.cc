// SPDX-License-Identifier: GPL-3.0-or-later
#include "algo/locale.h"
#include "algo/str.h"
#include "io/file.h"
#include "io/memory_byte_stream.h"
#include "virtual_file_system.h"

// This project supplies individual NOA entries to the in-memory decoder. The
// upstream ERI implementation has an optional reference-file lookup; game
// assets used here are complete images, so the extension does not mount a
// second filesystem and returns no external base image for that optional path.
namespace au {
namespace algo {
std::vector<std::string> split(const std::string &input, const char separator, const bool keep_separators) {
    std::vector<std::string> tokens;
    size_t start = 0;
    size_t end = 0;
    while ((end = input.find(separator, start)) != std::string::npos) {
        const size_t token_end = end + (keep_separators ? 1 : 0);
        if (token_end > start) tokens.push_back(input.substr(start, token_end - start));
        start = end + 1;
    }
    if (start < input.size()) tokens.push_back(input.substr(start));
    return tokens;
}

std::string replace_all(const std::string &input, const std::string &from, const std::string &to) {
    if (from.empty()) return input;
    std::string output;
    size_t start = 0;
    size_t found = 0;
    while ((found = input.find(from, start)) != std::string::npos) {
        output.append(input, start, found - start);
        output += to;
        start = found + from.size();
    }
    output.append(input, start, std::string::npos);
    return output;
}

bstr utf16_to_utf8(const bstr &input) {
    std::string output;
    output.reserve(input.size());
    for (size_t i = 0; i + 1 < input.size(); i += 2) {
        uint32_t codepoint = static_cast<uint32_t>(input[i])
            | (static_cast<uint32_t>(input[i + 1]) << 8);
        if (codepoint >= 0xD800 && codepoint <= 0xDBFF && i + 3 < input.size()) {
            const uint32_t low = static_cast<uint32_t>(input[i + 2])
                | (static_cast<uint32_t>(input[i + 3]) << 8);
            if (low >= 0xDC00 && low <= 0xDFFF) {
                codepoint = 0x10000 + ((codepoint - 0xD800) << 10) + (low - 0xDC00);
                i += 2;
            } else {
                codepoint = 0xFFFD;
            }
        } else if (codepoint >= 0xD800 && codepoint <= 0xDFFF) {
            codepoint = 0xFFFD;
        }
        if (codepoint <= 0x7F) {
            output.push_back(static_cast<char>(codepoint));
        } else if (codepoint <= 0x7FF) {
            output.push_back(static_cast<char>(0xC0 | (codepoint >> 6)));
            output.push_back(static_cast<char>(0x80 | (codepoint & 0x3F)));
        } else if (codepoint <= 0xFFFF) {
            output.push_back(static_cast<char>(0xE0 | (codepoint >> 12)));
            output.push_back(static_cast<char>(0x80 | ((codepoint >> 6) & 0x3F)));
            output.push_back(static_cast<char>(0x80 | (codepoint & 0x3F)));
        } else {
            output.push_back(static_cast<char>(0xF0 | (codepoint >> 18)));
            output.push_back(static_cast<char>(0x80 | ((codepoint >> 12) & 0x3F)));
            output.push_back(static_cast<char>(0x80 | ((codepoint >> 6) & 0x3F)));
            output.push_back(static_cast<char>(0x80 | (codepoint & 0x3F)));
        }
    }
    return bstr(output);
}
} // namespace algo

std::unique_ptr<io::File> VirtualFileSystem::get_by_name(const std::string &) {
    return nullptr;
}

namespace io {
path::path() : p() {}
path::path(const char *value) : p(value ? value : "") {}
path::path(const std::string &value) : p(value) {}

File::File(const au::io::path &file_path, std::unique_ptr<BaseByteStream> input_stream)
    : stream_holder(std::move(input_stream)), stream(*stream_holder), path(file_path) {}

File::File(const au::io::path &file_path, const bstr &data)
    : File(file_path, std::make_unique<MemoryByteStream>(data)) {}

File::~File() {}
} // namespace io
} // namespace au
