// SPDX-License-Identifier: GPL-3.0-or-later
#include "entis_fixture.h"
#include "container.h"
#include "mei_frame.h"
#include "../../media/mei_open.h"
#include "../../media/mei_pcm_pipeline.h"
#include "../../media/mei_prefetch.h"

#include <array>
#include <chrono>
#include <future>
#include <iostream>
#include <stdexcept>

namespace codec = yzk::codec;
using codec::MeiFrameRecord;
using namespace yzk::media;
using namespace std::chrono_literals;
#include "../../media/mei_scalar_source.inc"

static void check(bool value, const char *why) {
    if (!value) throw std::runtime_error(why);
}

template<class Predicate> static void await(Predicate next) {
    const auto deadline = std::chrono::steady_clock::now() + 30s;
    while (!next()) {
        check(std::chrono::steady_clock::now() < deadline, "native worker exceeded concurrent test deadline");
        std::this_thread::sleep_for(200us);
    }
}

template<class Worker, class Check>
static bool consume(Worker &worker, std::uint64_t generation, Check validate) {
    return worker.consume(generation, [&](const auto &completion) {
        if (completion.failure) std::rethrow_exception(completion.failure);
        check(completion.generation == generation && completion.value.has_value(), "wrong native worker generation");
        validate(*completion.value);
    });
}

int main(int argc, char **argv) try {
    const bool real = argc == 2;
    check(argc <= 2, "pass only an optional positive MEI fixture path");
    std::shared_ptr<const codec::ImmutableMeiSource> source;
    if (real) {
        MeiOpenWorker loader(256U << 20);
        const std::string filename(argv[1]);
        const auto g = loader.submit(256U << 20, [filename](const auto &cancel) { return open_movie_file(filename, cancel); });
        await([&] { return consume(loader, g, [&](const auto &movie) {
            check(bool(movie), movie.status.message());
            source = movie.value.source;
        }); });
        check(loader.idle(), "completed native open did not release its reservation");
    } else {
        source = std::make_shared<const codec::ImmutableMeiSource>(codec::test_fixture::make_mei(20));
    }
    auto parsed = codec::inspect_mei(source->view());
    check(bool(parsed), parsed.status.message());
    const auto view = source->view();
    auto backend = std::make_shared<const MeiScalarSource>(view.data, view.size,
        parsed.value.width, parsed.value.height, parsed.value.frames);
    const std::size_t video_peak = 96U << 20; // test worker bound, not a whole-game estimate
    const std::size_t audio_peak = 128U << 20;
    constexpr std::size_t queue_bytes = 64U << 20;
    const std::size_t real_video_extent = std::min<std::size_t>(180, parsed.value.frames.size());
    const auto &first = parsed.value.frames.front();
    auto first_decoded = codec::decode_mei_frame(
        {view.data + first.offset, first.payload_size}, parsed.value.width,
        parsed.value.height, first);
    check(bool(first_decoded), first_decoded.status.message());
    const auto reference = first_decoded.value.reference_rgba.empty()
        ? std::move(first_decoded.value.rgba) : std::move(first_decoded.value.reference_rgba);

    const auto state = std::make_shared<PcmPumpState>();
    MeiWorker video(video_peak);
    PcmPumpWorker audio(audio_peak);
    auto opened = audio.submit(audio_peak, [state, source](const auto &cancel) {
        return state->open_shared(source, cancel);
    });
    await([&] { return consume(audio, opened, [](const auto &outcome) {
        check(outcome.kind == PcmMessage::opened && outcome.format.frames > 0, "actual PCM packet worker must open");
    }); });

    std::size_t committed_groups = 0, successful_audio = 0, canceled_live = 0;
    const unsigned rounds = real ? 24 : 60;
    for (unsigned i = 0; i < rounds; ++i) {
        const bool overlap_cancel = (i % 3 == 0);
        struct Round {
            std::promise<void> video_started, audio_started;
        };
        auto sync = std::make_shared<Round>();
        auto v_entered = sync->video_started.get_future();
        auto a_entered = sync->audio_started.get_future();
        // Each job really occupies its lane: confirm entry before trying
        // another full reservation. Cancellation is never a substitute for
        // the result generation or releasing old ownership.
        const auto previous_v = video.submit(video_peak, [backend, &reference, sync, overlap_cancel, queue_bytes](const auto &cancel) {
            if (!overlap_cancel) sync->video_started.set_value();
            auto pending = decode_mei_group(*backend, 0, reference, 0, queue_bytes, cancel);
            if (overlap_cancel) {
                // Hold a real decoded result in the active generation, not a
                // fabricated placeholder. Cancel must prevent its publication.
                check(pending.status == MeiBatch::Status::Ready, "positive active video fixture did not decode");
                sync->video_started.set_value();
                while (!cancel.requested()) std::this_thread::yield();
            }
            return pending;
        });
        const auto prior_epoch = 2 * i + 1;
        const auto previous_a = audio.submit(audio_peak, [state, sync, overlap_cancel, prior_epoch](const auto &cancel) {
            if (!overlap_cancel) sync->audio_started.set_value();
            auto pending = state->next(prior_epoch, 0, false, 16, cancel);
            // The asset-free movie is authored from four-sample chunks.
            // One worker request must combine them into a 16-frame packet.
            check(pending.kind == PcmMessage::samples && pending.pcm.size() >= 16 * 2,
                  "bounded worker packet failed to combine ordinary small PCM chunks");
            if (overlap_cancel) {
                check(pending.kind == PcmMessage::samples && !pending.pcm.empty(), "positive active PCM fixture did not decode");
                sync->audio_started.set_value();
                while (!cancel.requested()) std::this_thread::yield();
            }
            return pending;
        });
        check(previous_v > 0 && previous_a > 0, "first generation not admitted");
        check(v_entered.wait_for(30s) == std::future_status::ready &&
              a_entered.wait_for(30s) == std::future_status::ready, "actual lanes did not overlap");
        if (overlap_cancel) {
            check(video.submit(1, [](const auto &) { return MeiBatch{}; }) == 0 &&
                  audio.submit(1, [](const auto &) { return PcmPacket{}; }) == 0,
                  "overlapping reservation should be refused while each worker is active");
            check(video.reserved_bytes() == video_peak && audio.reserved_bytes() == audio_peak,
                  "rejected work changed old producer ownership");
            video.cancel();
            audio.cancel();
            video.wait_idle();
            audio.wait_idle();
            check(!video.consume(previous_v, [](const auto &) {}) &&
                  !audio.consume(previous_a, [](const auto &) {}), "retired native media generation leaked");
            canceled_live += 2;
        } else {
            bool v_done = false, a_done = false;
            await([&] {
                if (!v_done) v_done = consume(video, previous_v, [](const auto &batch) {
                    check(batch.status == MeiBatch::Status::Ready && !batch.frames.empty(), "normal video group missing");
                });
                if (!a_done) a_done = consume(audio, previous_a, [](const auto &packet) {
                    check(packet.kind == PcmMessage::samples && packet.first_frame == 0 && !packet.pcm.empty(),
                          "normal PCM packet missing");
                });
                return v_done && a_done;
            });
            ++committed_groups;
            ++successful_audio;
        }

        const auto target_frame = 1 + i % (real_video_extent - 1);
        const auto target_audio = std::int64_t(real ? 137 * i : i % 70);
        const auto epoch = prior_epoch + 1;
        const auto selected_v = video.submit(video_peak, [backend, target_frame, queue_bytes](const auto &cancel) {
            return decode_mei_seek(*backend, target_frame, 0, queue_bytes, cancel);
        });
        const auto selected_a = audio.submit(audio_peak, [state, target_audio, epoch](const auto &cancel) {
            return state->next(epoch, target_audio, false, 8, cancel);
        });
        bool got_v = false, got_a = false;
        await([&] {
            if (!got_v) got_v = consume(video, selected_v, [&](const auto &batch) {
                check(batch.status == MeiBatch::Status::Ready && !batch.frames.empty() &&
                      batch.frames.front().index == target_frame, "async video seek selected wrong display");
            });
            if (!got_a) got_a = consume(audio, selected_a, [&](const auto &packet) {
                check(packet.kind == PcmMessage::samples && packet.epoch == epoch &&
                      packet.first_frame == std::uint64_t(target_audio) && !packet.pcm.empty(),
                      "async PCM seek selected wrong epoch or range");
            });
            return got_v && got_a;
        });
        ++committed_groups;
        ++successful_audio;
        check(video.idle() && audio.idle(), "consumed generation retained its reservation");
    }
    std::cout << "PASS actual neutral worker pumps: source=" << (real ? "real" : "generated")
              << " video=" << committed_groups << " pcm=" << successful_audio
              << " canceled_alive=" << canceled_live << " video_peak_reserved=" << video.high_water_bytes()
              << " audio_peak_reserved=" << audio.high_water_bytes() << '\n';
} catch (const std::exception &error) {
    std::cerr << error.what() << '\n';
    return 1;
}
