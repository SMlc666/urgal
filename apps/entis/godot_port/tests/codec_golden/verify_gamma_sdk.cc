// SPDX-License-Identifier: GPL-3.0-or-later
// Compares one exact pinned, valid SDK-witness stream; not a general decoder.
#include <algorithm>
#include <array>
#include <fstream>
#include <iostream>
#include <iterator>
#include <vector>

#include "dec/entis/common/gamma_decoder.h"

template <size_t N>
static bool read_exact(const char *path, std::array<au::u8, N> &dest) {
    std::ifstream in(path, std::ios::binary);
    return static_cast<bool>(in.read(reinterpret_cast<char *>(dest.data()), N))
        && in.peek() == std::char_traits<char>::eof();
}

int main(int argc, char **argv) {
    if (argc != 3) return 2;
    constexpr size_t samples = 344065;
    static std::array<au::u8, 110620> input;
    static std::array<au::u8, samples> expected, actual;
    if (!read_exact(argv[1], input) || !read_exact(argv[2], expected)) return 2;

    for (const size_t slice : {1U, 4093U, 65537U, static_cast<unsigned>(samples)}) {
        au::dec::entis::common::GammaDecoder decoder;
        const au::bstr bytes(input.data(), input.size());
        decoder.set_input(bytes);
        decoder.set_stream_limit(samples);
        decoder.reset();
        for (size_t offset = 0; offset < samples;) {
            const size_t count = std::min(slice, samples - offset);
            decoder.decode(actual.data() + offset, count);
            offset += count;
        }
        if (actual != expected) return 1;
    }
    std::cout << "SDK Gamma: 344065 exact symbols across four request sizes\n";
}
