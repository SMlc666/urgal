// SPDX-License-Identifier: GPL-3.0-or-later
#include "entis_fixture.h"
#include "mei_pcm_stream.h"

#include <algorithm>
#include <iostream>
#include <stdexcept>

using namespace yzk::codec;

static void check(bool condition, const char *label) {
    if (!condition)
        throw std::runtime_error(label);
}

static void check_unsigned_stream(std::uint32_t channels) {
    auto source = std::make_shared<const ImmutableMeiSource>(test_fixture::make_mei(2, channels));
    auto opened = MeiPcmStream::open(source, 4U * 1024U * 1024U);
    check(static_cast<bool>(opened), opened.status.message());
    auto &stream = *opened.value;
    const auto format = stream.format();
    check(format.frames == 8 && format.channels == channels && format.sample_rate == 8000
          && format.encoding == MeiPcmEncoding::u8 && format.bytes_per_sample() == 1,
          "unsigned stream did not preserve source metadata");
    struct Expected { std::uint64_t first; std::size_t channels; bool ready; } expected{0, channels, false};
    const auto take = [](void *context, const MeiPcmBlock &block) {
        const auto &expected = *static_cast<Expected *>(context);
        static constexpr std::uint8_t samples[] = {96, 192, 32, 128};
        check(block.first_frame == expected.first && block.interleaved.size == block.frame_count * expected.channels,
              "unsigned stream range used signed-stereo byte geometry");
        for (std::size_t i = 0; i < block.interleaved.size; ++i)
            check(block.interleaved.data[i] == samples[(block.first_frame + i / expected.channels) % 4],
                  "unsigned stream samples changed");
        return expected.ready;
    };
    check(stream.pull({take, &expected}).value == PcmPull::back_pressure && stream.next_frame() == 0,
          "unsigned stream backpressure advanced the source");
    expected.ready = true;
    check(stream.pull({take, &expected}).value == PcmPull::delivered && stream.next_frame() == 4,
          "unsigned stream could not retry the original bytes");
    const auto seek = stream.seek(5, 2);
    expected.first = 5;
    check(seek && seek.value == PcmSeek::positioned
          && stream.pull({take, &expected}).value == PcmPull::delivered && stream.next_frame() == 8,
          "unsigned stream mid-chunk frame offset changed");
    check(stream.pull({take, &expected}).value == PcmPull::end,
          "unsigned stream published data beyond its declared end");
}

int main() try {
    check_unsigned_stream(1);
    check_unsigned_stream(2);
    auto source = std::make_shared<const ImmutableMeiSource>(test_fixture::make_mei(6));
    auto opened = MeiPcmStream::open(source, 4U * 1024U * 1024U);
    check(static_cast<bool>(opened), opened.status.message());
    check(opened.value->format().frames == 24 && opened.value->format().channels == 1 &&
          opened.value->format().sample_rate == 8000, "wrong declared PCM metadata");
    check(opened.value->accounted_bytes() > source->view().size, "working memory excluded");
    auto &stream = *opened.value;
    struct Expected {
        std::uint64_t first;
        std::uint64_t count;
        bool accept;
        unsigned calls = 0;
    } expected{0, 4, false};
    const auto verify = [](void *state, const MeiPcmBlock &block) {
        auto &expected = *static_cast<Expected *>(state);
        ++expected.calls;
        check(block.first_frame == expected.first && block.frame_count == expected.count, "wrong block range");
        check(block.interleaved.size == block.frame_count * 2, "wrong sample width");
        check(std::all_of(block.interleaved.data,
                          block.interleaved.data + block.interleaved.size,
                          [](auto b) { return b == 0; }), "generated stream must be silent");
        return expected.accept;
    };
    auto result = stream.pull({verify, &expected});
    check(result && result.value == PcmPull::back_pressure && stream.next_frame() == 0, "pressure advanced cursor");
    const auto stop = [](const void *) noexcept { return true; };
    result = stream.pull({verify, &expected}, {stop, nullptr});
    check(result && result.value == PcmPull::cancelled && expected.calls == 1, "cancel published pending block");
    expected.accept = true;
    result = stream.pull({verify, &expected});
    check(result && result.value == PcmPull::delivered && stream.next_frame() == 4, "stream did not retry same block");

    auto outside_budget = stream.seek(15, 1);
    check(!outside_budget && outside_budget.status.code == ErrorCode::exhausted && stream.next_frame() == 4,
          "pre-roll exhaustion changed cursor");
    unsigned checks = 0;
    // Count calls without throwing: cancel after at least one decoded chunk.
    const auto cancel_midway = [](const void *state) noexcept {
        auto &count = *const_cast<unsigned *>(static_cast<const unsigned *>(state));
        return ++count >= 3;
    };
    auto cancelled = stream.seek(15, 3, {cancel_midway, &checks});
    check(cancelled && cancelled.value == PcmSeek::cancelled && stream.next_frame() == 4,
          "transactional cancellation replaced the live decoder");
    auto sliced = stream.seek_step(15, 1);
    check(sliced && sliced.value == PcmSeek::pending && stream.next_frame() == 4,
          "incomplete seek changed the active cursor");
    auto cancelled_step = stream.seek_step(15, 1, {stop, nullptr});
    check(cancelled_step && cancelled_step.value == PcmSeek::cancelled && stream.next_frame() == 4,
          "cancelled seek step changed active cursor");
    for (unsigned i = 0; i < 3; ++i) {
        sliced = stream.seek_step(15, 1);
        check(sliced && sliced.value == PcmSeek::pending && stream.next_frame() == 4,
              "predictor was not rebuilt under the one-chunk slice bound");
    }
    sliced = stream.seek_step(15, 1);
    check(sliced && sliced.value == PcmSeek::positioned && stream.next_frame() == 15,
          "staged exact seek did not commit sample 15");
    auto seek = stream.seek(15, 0, {}, PcmWarmup::validated_initializers);
    check(seek && seek.value == PcmSeek::positioned && stream.next_frame() == 15, "exact restart failed");
    expected = {15, 1, true};
    result = stream.pull({verify, &expected});
    check(result && result.value == PcmPull::delivered && stream.next_frame() == 16,
          "mid-chunk seek range wrong");
    seek = stream.seek(24, 0);
    check(seek && seek.value == PcmSeek::positioned &&
          stream.pull({verify, &expected}).value == PcmPull::end, "declared end must not produce extra samples");
    seek = stream.seek(0, 0);
    check(seek && seek.value == PcmSeek::positioned && stream.next_frame() == 0, "rewind after EOF failed");
    std::cout << "PASS contiguous PCM, held block, bounded transactional seek and EOF\n";
} catch (const std::exception &error) {
    std::cerr << error.what() << '\n';
    return 1;
}
