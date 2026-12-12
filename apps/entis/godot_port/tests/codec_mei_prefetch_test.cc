// SPDX-License-Identifier: GPL-3.0-or-later
#include "../tools/codec/media/mei_prefetch.h"
#include <array>
#include <chrono>
#include <iostream>

using namespace yzk::media;
using namespace std::chrono_literals;

static void check(bool condition) {
    if (!condition)
        throw std::runtime_error("prefetch MEI invariant failed");
}

struct Fixture final : MeiFrameSource {
    static constexpr std::array<char, 8> sequence{'I', 'B', 'B', 'P', 'B', 'I', 'B', 'P'};
    std::size_t frame_count() const noexcept override { return sequence.size(); }
    std::size_t frame_bytes() const noexcept override { return 4; }
    char picture_type(std::size_t index) const noexcept override { return sequence[index]; }
    DecodedPicture decode(std::size_t index, const Bytes &previous, const Bytes &next,
                          uint32_t flags) const override {
        Bytes pixels(4, static_cast<uint8_t>(index) + static_cast<uint8_t>(flags));
        Bytes reference(4, static_cast<uint8_t>(sequence[index]));
        if (sequence[index] == 'B')
            check(previous[0] != (index - 1) && next[0] == (index < 3 || index > 5 ? 'P' : 'I'));
        if (sequence[index] == 'P')
            check(previous[0] == 'I');
        return {std::move(pixels), std::move(reference), {}};
    }
};

template <class Consumer>
static void receive(MeiWorker &worker, uint64_t generation, Consumer consumer) {
    check(generation != 0);
    const auto end = std::chrono::steady_clock::now() + 2s;
    for (;;) {
        const bool received = worker.consume(generation, [&](const auto &completion) {
            if (completion.failure)
                std::rethrow_exception(completion.failure);
            check(completion.value.has_value());
            consumer(*completion.value);
        });
        if (received)
            break;
        check(std::chrono::steady_clock::now() < end);
        std::this_thread::sleep_for(1ms);
    }
}

int main() {
    const Fixture fixture;
    MeiWorker worker(128);
    receive(worker, worker.submit(80, [&](const auto &cancel) {
        return decode_mei_group(fixture, 0, Bytes(4, 'I'), 10, 36, cancel);
    }), [](const auto &group) {
        check(group.status == MeiBatch::Status::Ready && group.anchor_index == 3);
        check(group.anchor_pixels[0] == 'P' && group.frames.size() == 3);
        for (std::size_t i = 0; i < group.frames.size(); ++i) {
            check(group.frames[i].index == i + 1 && group.frames[i].pixels[0] == i + 11);
        }
    });
    receive(worker, worker.submit(80, [&](const auto &cancel) {
        return decode_mei_seek(fixture, 4, 20, 36, cancel);
    }), [](const auto &seek) {
        check(seek.status == MeiBatch::Status::Ready && seek.anchor_index == 5);
        check(seek.anchor_pixels[0] == 'I' && seek.frames.size() == 2);
        check(seek.frames[0].index == 4 && seek.frames[0].pixels[0] == 24);
        check(seek.frames[1].index == 5 && seek.frames[1].pixels[0] == 25);
    });
    receive(worker, worker.submit(80, [&](const auto &cancel) {
        return decode_mei_group(fixture, 7, Bytes(4, 'P'), 0, 36, cancel);
    }), [](const auto &eof) { check(eof.status == MeiBatch::Status::End && eof.frames.empty()); });
    receive(worker, worker.submit(80, [&](const auto &cancel) {
        return decode_mei_group(fixture, 0, Bytes(4, 'I'), 0, 8, cancel);
    }), [](const auto &full) { check(full.status == MeiBatch::Status::Error && full.frames.empty()); });
    check(worker.idle());
    std::cout << "PASS I/P/B presentation, distinct reference pixels, seek continuation, EOF and strict queue limit\n";
}
