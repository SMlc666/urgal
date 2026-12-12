// SPDX-License-Identifier: GPL-3.0-or-later
#include "container.h"
#include "mei_frame.h"
#include "../../media/mei_adaptive_tiles.h"

#include <algorithm>
#include <array>
#include <charconv>
#include <chrono>
#include <cstdint>
#include <fstream>
#include <iostream>
#include <string_view>
#include <utility>
#include <vector>

namespace {

using namespace yzk::codec;
using Bytes = std::vector<uint8_t>;
using Clock = std::chrono::steady_clock;

constexpr std::size_t kMeasuredProbeThreshold = 384;

ByteView view(const Bytes &data) { return {data.data(), data.size()}; }
const Bytes &reference(const DecodedMeiFrame &frame) {
    return frame.reference_rgba.empty() ? frame.rgba : frame.reference_rgba;
}

bool same(const DecodedMeiFrame &a, const DecodedMeiFrame &b) {
    return a.entropy_decoded == b.entropy_decoded
        && a.coefficients == b.coefficients
        && a.rgba == b.rgba && a.reference_rgba == b.reference_rgba
        && a.minimum_luma == b.minimum_luma && a.maximum_luma == b.maximum_luma;
}

template <class Int>
bool parse(std::string_view arg, Int &value) {
    const auto parsed = std::from_chars(arg.data(), arg.data() + arg.size(), value);
    return parsed.ec == std::errc{} && parsed.ptr == arg.data() + arg.size();
}

int run(const char *path, uint32_t flags, size_t limit) {
    std::ifstream file(path, std::ios::binary | std::ios::ate);
    const auto length = file.tellg();
    if (length <= 0 || length > 128 * 1024 * 1024)
        return 2;
    Bytes source(static_cast<size_t>(length));
    if (!file.seekg(0) || !file.read(reinterpret_cast<char *>(source.data()), length))
        return 2;
    const auto inspected = inspect_mei(view(source));
    if (!inspected) {
        std::cerr << inspected.status.message() << '\n';
        return 2;
    }
    const auto &movie = inspected.value;
    yzk::media::MeiAdaptiveTiles scheduler;
    size_t leased_jobs = 0;
    std::array<std::vector<double>, 2> timings;
    size_t decoded = 0;
    const auto decode = [&](size_t index, ByteView previous, ByteView next, DecodedMeiFrame &out) {
        const auto &record = movie.frames[index];
        const ByteView payload{source.data() + record.offset, record.payload_size};
        Result<DecodedMeiFrame> samples[2];
        for (size_t turn = 0; turn < 2; ++turn) {
            const size_t mode = (decoded + turn) % 2;
            const auto start = Clock::now();
            const auto lease = scheduler.acquire(movie.width, movie.height, kMeasuredProbeThreshold,
                mode ? yzk::media::MeiTileBudget{2, 1} : yzk::media::MeiTileBudget{1, 1});
            const auto executor = lease.executor();
            samples[mode] = decode_mei_frame(payload, movie.width, movie.height, record, previous, next,
                flags, executor);
            const auto stop = Clock::now();
            if (!samples[mode]) {
                std::cerr << "Frame " << index << ": " << samples[mode].status.message() << '\n';
                return false;
            }
            if (executor.run)
                ++leased_jobs;
            if (decoded >= 8)
                timings[mode].push_back(std::chrono::duration<double, std::milli>(stop - start).count());
        }
        if (!same(samples[0].value, samples[1].value)) {
            std::cerr << "Parallel output differs at frame " << index << '\n';
            return false;
        }
        ++decoded;
        out = std::move(samples[0].value);
        return true;
    };
    DecodedMeiFrame anchor;
    if (movie.frames.empty() || movie.frames.front().picture_type != 'I' || !decode(0, {}, {}, anchor))
        return 1;
    const size_t end = limit == 0 ? movie.frames.size() : std::min(limit, movie.frames.size());
    for (size_t first = 1; first < end;) {
        size_t next = first;
        while (next < movie.frames.size() && movie.frames[next].picture_type == 'B')
            ++next;
        if (next == movie.frames.size())
            return 1;
        DecodedMeiFrame following;
        const ByteView previous = view(reference(anchor));
        if (!decode(next, movie.frames[next].picture_type == 'I' ? ByteView{} : previous, {}, following))
            return 1;
        for (size_t b = first; b < std::min(end, next); ++b) {
            DecodedMeiFrame discarded;
            if (!decode(b, previous, view(reference(following)), discarded))
                return 1;
        }
        first = next + 1;
        anchor = std::move(following);
    }
    const auto blocks = ((movie.width + 15) / 16) * ((movie.height + 15) / 16);
    if (leased_jobs != (movie.height > 16 && blocks >= kMeasuredProbeThreshold ? decoded : 0))
        return 1;
    std::cout << "PASS MEI serial/adaptive exact: flags=" << flags << " decoded=" << decoded
        << " aux_jobs=" << leased_jobs << " macroblocks=" << blocks;
    if (!timings[0].empty()) {
        std::cout << " p50/p95 decoder ms [serial,adaptive]";
        for (auto &series : timings) {
            std::sort(series.begin(), series.end());
            std::cout << ' ' << series[series.size() / 2] << '/' << series[(series.size() * 95 + 99) / 100 - 1];
        }
    }
    std::cout << '\n';
    return 0;
}

} // namespace

int main(int argc, char **argv) {
    uint32_t flags = 0;
    size_t limit = 0;
    if (argc < 2 || argc > 4 || (argc > 2 && !parse(argv[2], flags))
        || (argc > 3 && !parse(argv[3], limit))) {
        std::cerr << "usage: codec_mei_tile_probe /explicit/licensed/input.mei [decimal-flags] [frame-limit]\n";
        return 2;
    }
    return run(argv[1], flags, limit);
}
