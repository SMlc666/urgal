// SPDX-License-Identifier: GPL-3.0-or-later
#include "container.h"
#include "entis_fixture.h"
#include "shading.h"

#include <chrono>
#include <cstdint>
#include <cstdlib>
#include <iomanip>
#include <iostream>

namespace {

template<class Callback>
void benchmark(const char *label, unsigned warmup, unsigned runs, Callback run) {
    std::uint64_t witness = 0;
    for (unsigned i = 0; i < warmup; ++i)
        witness += run();
    const auto start = std::chrono::steady_clock::now();
    for (unsigned i = 0; i < runs; ++i)
        witness += run();
    const auto end = std::chrono::steady_clock::now();
    const std::chrono::duration<double, std::nano> elapsed(end - start);
    std::cout << label << ": " << std::fixed << std::setprecision(1)
              << elapsed.count() / runs << " ns/call ("
              << runs << " calls, witness=" << witness << ")\n";
}

template<class Result>
const auto &require(const Result &result) {
    if (!result) {
        std::cerr << "Benchmark fixture was not accepted\n";
        std::exit(EXIT_FAILURE);
    }
    return result.value;
}

bool shading_probe(void *state, const std::uint8_t *rgba, std::size_t bytes) {
    auto &witness = *static_cast<std::uint64_t *>(state);
    witness += bytes + rgba[0] + rgba[bytes / 2] + rgba[bytes - 1];
    return true;
}

} // namespace

int main() {
    using namespace yzk::codec;
    using namespace yzk::codec::test_fixture;

    const auto eri = make_eri();
    const auto mio = make_mio(64);
    const auto mei = make_mei(64);
    Bytes rgba(800 * 600 * 4);
    for (std::uint32_t i = 0; i < rgba.size(); ++i)
        rgba[i] = static_cast<std::uint8_t>((i * 0x9e3779b9u) >> 24);

    std::cout << "In-memory hot path only (no I/O, media decode, engine or GPU)\n";
    benchmark("ERI preflight (2x2 Gray8)", 200, 100000, [&] {
        const auto result = inspect_eri(view(eri));
        const auto &image = require(result);
        return image.width * image.height;
    });
    benchmark("MIO preflight (64 PCM16 chunks)", 200, 30000, [&] {
        const auto result = inspect_mio(view(mio));
        const auto &audio = require(result);
        return audio.decoded_audio_bytes + audio.chunk_count;
    });
    benchmark("MEI index (3 frames, 64 PCM16 chunks)", 200, 30000, [&] {
        const auto result = inspect_mei(view(mei));
        const auto &movie = require(result);
        return movie.frames.back().offset + movie.declared_samples;
    });
    benchmark("Shading scalar levels (800x600 RGBA8)", 2, 8, [&] {
        std::uint64_t witness = 0;
        if (!build_shading_levels(view(rgba), 800, 600, shading_probe, &witness))
            std::exit(EXIT_FAILURE);
        return witness;
    });
}
