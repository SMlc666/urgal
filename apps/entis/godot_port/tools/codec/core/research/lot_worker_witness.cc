// SPDX-License-Identifier: GPL-3.0-or-later
// Standalone evidence only. Use the engine's existing neutral D transport
// over immutable, qualified LotMovie. No GDExtension/runtime admission.
#include "lot_movie.h"
#include "mei_prefetch.h"
#include <openssl/sha.h>

#include <algorithm>
#include <array>
#include <atomic>
#include <chrono>
#include <fstream>
#include <future>
#include <iostream>
#include <limits>
#include <string>
#include <string_view>
#include <thread>
#include <utility>

namespace {
using namespace yzk::codec;
using namespace yzk::media;
using lot::FilterMode;
using lot::LotMovie;
using namespace std::chrono_literals;

void check(bool ok, const char *reason) {
    if (!ok) throw std::runtime_error(reason);
}
ByteView view(const Bytes &bytes) { return {bytes.data(), bytes.size()}; }

std::string sha(ByteView bytes) {
    std::array<unsigned char, SHA256_DIGEST_LENGTH> digest{};
    check(SHA256(bytes.data, bytes.size, digest.data()) != nullptr, "could not hash witness bytes");
    const char *hex = "0123456789abcdef";
    std::string result;
    for (auto byte : digest) {
        result.push_back(hex[byte >> 4]);
        result.push_back(hex[byte & 15]);
    }
    return result;
}

std::string rgb_sha(const Bytes &rgba) {
    check(!rgba.empty() && rgba.size() % 4 == 0, "RGBA witness surface length");
    Bytes rgb;
    rgb.reserve(rgba.size() / 4 * 3);
    for (std::size_t i = 0; i < rgba.size(); i += 4) {
        check(rgba[i + 3] == 255, "positive LOT RGB surfaces must remain opaque");
        rgb.insert(rgb.end(), rgba.begin() + i, rgba.begin() + i + 3);
    }
    return sha(view(rgb));
}

void emit_surface(const char *route, std::size_t target, std::size_t index, const Bytes &rgba) {
    std::cout << "{\"route\":\"" << route << "\",\"target\":" << target
              << ",\"index\":" << index << ",\"sha256\":\"" << rgb_sha(rgba) << "\"}\n";
}

struct BorrowedPrediction {
    explicit BorrowedPrediction(std::size_t target) : target(target) {}
    std::size_t target;
    Bytes previous, next;
};

class Source final : public MeiFrameSource {
public:
    explicit Source(std::shared_ptr<const LotMovie> movie, std::shared_ptr<BorrowedPrediction> evidence = {})
        : movie_(std::move(movie)), evidence_(std::move(evidence)) {}
    std::size_t frame_count() const noexcept override { return movie_->metadata().frames.size(); }
    std::size_t frame_bytes() const noexcept override { return movie_->memory_quote().surface_bytes; }
    char picture_type(std::size_t i) const noexcept override { return movie_->metadata().frames[i].picture_type; }
    DecodedPicture decode(std::size_t i, const Bytes &previous, const Bytes &next,
                         std::uint32_t flags) const override {
        const bool intra = picture_type(i) == 'I';
        auto transform = movie_->transform_at(i);
        check(transform && transform.value == (intra ? lot::PacketTransform::lapped_intra
                                                       : lot::PacketTransform::ordinary_dct),
              "typed anchor/differential transform did not agree with picture kind");
        if (evidence_ && evidence_->target == i && picture_type(i) == 'B') {
            evidence_->previous = previous;
            evidence_->next = next;
        }
        auto decoded = movie_->decode(i, static_cast<FilterMode>(flags),
                                      intra ? ByteView{} : view(previous), view(next));
        if (!decoded) return {{}, {}, decoded.status.message()};
        return {std::move(decoded.value.display), std::move(decoded.value.reference), {}};
    }
private:
    std::shared_ptr<const LotMovie> movie_;
    std::shared_ptr<BorrowedPrediction> evidence_;
};

template<class Predicate> void await(Predicate predicate) {
    const auto deadline = std::chrono::steady_clock::now() + 35s;
    while (!predicate()) {
        check(std::chrono::steady_clock::now() < deadline, "LOT worker did not reach witness boundary");
        std::this_thread::sleep_for(150us);
    }
}
template<class Worker, class Function>
void receive(Worker &worker, std::uint64_t generation, Function function) {
    check(generation != 0, "LOT worker request was not admitted");
    await([&] {
        return worker.consume(generation, [&](auto &event) {
            if (event.failure) std::rethrow_exception(event.failure);
            check(event.generation == generation && event.value.has_value(), "wrong worker generation");
            function(event);
        });
    });
}

struct OwnedSnapshot {
    MediaBudget::Lease source;
    LotMovie movie;
};

struct HeldGate {
    std::promise<void> cooked;
    std::atomic<bool> release{false};
};
struct ReleaseGate {
    std::shared_ptr<HeldGate> gate;
    ~ReleaseGate() { gate->release.store(true, std::memory_order_release); }
};

} // namespace

int main(int argc, char **argv) try {
    if (argc != 3) return 2;
    const std::string_view mode(argv[2]);
    if (mode != "0" && mode != "1024" && mode != "2048") return 2;
    const auto flags = mode == "2048" ? 2048u : mode == "1024" ? 1024u : 0u;
    std::ifstream file(argv[1], std::ios::binary | std::ios::ate);
    const auto length = file.tellg();
    check(length >= 64 && static_cast<std::uint64_t>(length) <= LotMovie::kMaxEncodedBytes,
          "official witness source length");
    auto input = std::make_shared<Bytes>(static_cast<std::size_t>(length));
    check(bool(file.seekg(0)) && bool(file.read(reinterpret_cast<char *>(input->data()), length)),
          "cannot read official LOT fixture");
    file.close();
    check(!inspect_mei(view(*input)), "ordinary MEI admission must remain off");

    constexpr std::uint64_t cap = 64ULL * 1024 * 1024;
    MediaBudget budget(cap); // isolated process-witness ledger, not a product RSS estimate
    DecodeWorker<Result<LotMovie>> opener(LotMovie::kMaxWorkingBytes);
    auto open_charge = budget.acquire(charge(MediaBytes::scratch, LotMovie::kMaxWorkingBytes));
    check(open_charge.has_value(), "LOT guarded open reservation");
    const auto open_generation = opener.submit(LotMovie::kMaxWorkingBytes, [input](const auto &cancel) {
        if (cancel.requested()) return Result<LotMovie>{};
        return LotMovie::open(view(*input));
    }, std::move(*open_charge));
    std::shared_ptr<const LotMovie> movie;
    receive(opener, open_generation, [&](auto &event) {
        auto &opened = *event.value;
        check(bool(opened), opened.status.message());
        const auto &quote = opened.value.memory_quote();
        auto retained = event.lease.transfer(MediaBytes::scratch,
            {quote.source_bytes, 0, 0, quote.index_bytes});
        check(retained.has_value(), "owned index/source did not transfer from guarded open");
        auto owner = std::make_shared<OwnedSnapshot>(OwnedSnapshot{std::move(*retained), std::move(opened.value)});
        movie = std::shared_ptr<const LotMovie>(owner, &owner->movie);
    });
    input.reset(); // Prove all subsequent work uses only the guarded snapshot.
    const auto &quote = movie->memory_quote();
    const auto &metadata = movie->metadata();
    const auto retained_source = quote.source_bytes + quote.index_bytes;
    check(budget.snapshot().total == retained_source && budget.snapshot().by_kind[0] == quote.source_bytes,
          "source/index publication should not retain the opening scratch peak");
    check(metadata.frames.size() == 7 && metadata.duration_ms == 350u, "pinned SDK picture timeline");
    const auto bytes = quote.surface_bytes;
    const auto queue = 2 * bytes; // Known largest group in this positive corpus.
    const auto video_peak = std::max(quote.lapped_picture_peak_bytes, quote.dct_picture_peak_bytes)
        + 8 * bytes; // overlapping queue, held raw predictors, witness RGB and publication copies
    const auto pcm_peak = std::max<std::uint64_t>(1, quote.pcm_peak_bytes) + 2 * metadata.declared_samples;
    check(quote.peak_bytes <= LotMovie::kMaxWorkingBytes && video_peak < cap / 2 && pcm_peak < cap / 2,
          "witness reservation outside its fixed scope");

    auto source = std::make_shared<const Source>(movie);
    MeiWorker video(2 * video_peak);
    DecodeWorker<Bytes> audio(pcm_peak);
    auto reserve_video = [&] {
        auto lease = budget.acquire(charge(MediaBytes::scratch, video_peak));
        check(lease.has_value(), "positive video request exhausted witness allowance");
        return std::move(*lease);
    };
    auto reserve_pcm = budget.acquire(charge(MediaBytes::scratch, pcm_peak));
    check(reserve_pcm.has_value(), "PCM job reservation");
    auto audio_generation = audio.submit(pcm_peak, [movie](const auto &cancel) {
        struct Sink {
            Bytes samples;
            unsigned calls = 0;
        } sink;
        if (cancel.requested()) return Bytes{};
        const auto allocate = [](void *opaque, std::size_t size) -> std::uint8_t * {
            auto &output = *static_cast<Sink *>(opaque);
            ++output.calls;
            output.samples.resize(size);
            return output.samples.data();
        };
        const auto status = movie->read_pcm({allocate, &sink});
        check(bool(status), status.message());
        check(sink.calls == (movie->metadata().has_audio() ? 1u : 0u),
              "silent input allocated PCM or soundtrack output was not one bounded buffer");
        return std::move(sink.samples);
    }, std::move(*reserve_pcm));

    // An ordinary correctly formatted group must still obey a small queue.
    auto generation = video.submit(video_peak, [source, flags, bytes](const auto &cancel) {
        return decode_mei_seek(*source, 1, flags, bytes, cancel);
    }, reserve_video());
    receive(video, generation, [&](auto &event) {
        check(event.value->status == MeiBatch::Status::Error && event.value->frames.empty(),
              "undersized positive picture queue admitted incorrectly");
    });

    // Initial picture and sequential successors through the D production
    // transport. A finished result and a still-pending/ready PCM job are
    // both charged while the caller inspects and publishes the image.
    Bytes anchor;
    std::optional<MediaBudget::Lease> held_frame;
    std::size_t prior = 0, emitted = 0;
    while (emitted < metadata.frames.size()) {
        generation = video.submit(video_peak, [source, flags, queue, prior, anchor, first = emitted == 0](const auto &cancel) {
            return first ? decode_mei_seek(*source, 0, flags, queue, cancel)
                : decode_mei_group(*source, prior, anchor, flags, queue, cancel);
        }, reserve_video());
        receive(video, generation, [&](auto &event) {
            auto &batch = *event.value;
            check(batch.status == MeiBatch::Status::Ready && batch.frames.size() <= 2,
                  "bounded sequential LOT worker group");
            const auto occupied = budget.snapshot();
            check(occupied.total >= retained_source + pcm_peak + video_peak &&
                occupied.by_kind[0] == quote.source_bytes && occupied.total <= cap,
                "finished video / pending PCM / unique source must remain jointly reserved");
            check(!budget.acquire(charge(MediaBytes::scratch, cap - occupied.total + 1)),
                  "combined reservation admitted too much");
            check(budget.snapshot().total == occupied.total, "rejected admission changed live amounts");
            for (const auto &item : batch.frames) {
                check(item.index == emitted++, "worker group reordered original presentation");
                emit_surface("sequential", 0, item.index, item.pixels);
                if (metadata.frames[item.index].picture_type == 'B')
                    emit_surface("b-reference", 0, item.index, item.pixels);
            }
            prior = batch.anchor_index;
            emit_surface("sequential-anchor", 0, prior, batch.anchor_pixels);
            auto held = event.lease.transfer(MediaBytes::scratch, charge(MediaBytes::frame, bytes));
            check(held.has_value(), "anchor publication lacked its frame lease");
            anchor = std::move(batch.anchor_pixels);
            held_frame = std::move(*held);
        });
    }
    generation = video.submit(video_peak, [source, flags, queue, prior, anchor](const auto &cancel) {
        return decode_mei_group(*source, prior, anchor, flags, queue, cancel);
    }, reserve_video());
    receive(video, generation, [](auto &event) {
        check(event.value->status == MeiBatch::Status::End && event.value->frames.empty(),
              "last stored reference is followed by EOF");
    });

    // Every exact seek; emit its selected picture, queued tail, anchor, and
    // bounded copies of the actual B predictor inputs for SDK comparison.
    for (std::size_t target = 0; target < metadata.frames.size(); ++target) {
        auto evidence = std::make_shared<BorrowedPrediction>(target);
        auto observer = std::make_shared<const Source>(movie, evidence);
        generation = video.submit(video_peak, [observer, target, flags, queue](const auto &cancel) {
            return decode_mei_seek(*observer, target, flags, queue, cancel);
        }, reserve_video());
        receive(video, generation, [&](auto &event) {
            const auto &batch = *event.value;
            check(batch.status == MeiBatch::Status::Ready && !batch.frames.empty()
                && batch.frames.front().index == target, "exact LOT seek target");
            std::size_t expected_anchor = target;
            while (metadata.frames[expected_anchor].picture_type == 'B') ++expected_anchor;
            check(batch.anchor_index == expected_anchor && batch.frames.size() == expected_anchor - target + 1,
                  "seek anchor provenance and ready tail");
            for (std::size_t i = 0; i < batch.frames.size(); ++i) {
                check(batch.frames[i].index == target + i, "seek-ready tail order");
                emit_surface("seek", target, batch.frames[i].index, batch.frames[i].pixels);
            }
            emit_surface("seek-anchor", target, batch.anchor_index, batch.anchor_pixels);
            if (metadata.frames[target].picture_type == 'B') {
                auto previous_index = target - 1;
                while (metadata.frames[previous_index].picture_type == 'B') --previous_index;
                emit_surface("borrowed-prev", target, previous_index, evidence->previous);
                emit_surface("borrowed-next", target, expected_anchor, evidence->next);
            } else {
                check(evidence->previous.empty() && evidence->next.empty(),
                      "witness should only retain B predictor observations");
            }
        });
    }

    auto cancelled_gate = std::make_shared<HeldGate>();
    auto cancelled_ready = cancelled_gate->cooked.get_future();
    {
        ReleaseGate release_on_exit{cancelled_gate};
        auto stale = video.submit(video_peak, [cancelled_gate, source, flags, queue](const auto &cancel) {
            auto cooked = decode_mei_seek(*source, 3, flags, queue, cancel);
            check(cooked.status == MeiBatch::Status::Ready, "cancelled LOT job must first cook real surfaces");
            cancelled_gate->cooked.set_value();
            while (!cancelled_gate->release.load(std::memory_order_acquire))
                std::this_thread::yield();
            check(cancel.requested(), "active cooked job was not cancelled");
            return cooked;
        }, reserve_video());
        check(stale > 0 && cancelled_ready.wait_for(35s) == std::future_status::ready, "cooked cancellation boundary");
        const auto before = budget.snapshot().total;
        video.cancel();
        check(budget.snapshot().total == before && !video.consume(stale, [](auto &) {}),
              "cancelled active generation released early or published");
        cancelled_gate->release.store(true, std::memory_order_release);
        video.wait_idle();
        check(!video.consume(stale, [](auto &) {}) && budget.snapshot().total == before - video_peak,
              "late cancelled completion must disappear with its own lease");
    }

    auto superseded_gate = std::make_shared<HeldGate>();
    auto superseded_ready = superseded_gate->cooked.get_future();
    {
        ReleaseGate release_on_exit{superseded_gate};
        auto old = video.submit(video_peak, [superseded_gate, source, flags, queue](const auto &cancel) {
            auto cooked = decode_mei_seek(*source, 1, flags, queue, cancel);
            check(cooked.status == MeiBatch::Status::Ready, "superseded job must be cooked");
            superseded_gate->cooked.set_value();
            while (!superseded_gate->release.load(std::memory_order_acquire))
                std::this_thread::yield();
            check(cancel.requested(), "new seek did not supersede the old one");
            return cooked;
        }, reserve_video());
        check(old > 0 && superseded_ready.wait_for(35s) == std::future_status::ready, "supersession boundary");
        auto newer = video.submit(video_peak, [source, flags, queue](const auto &cancel) {
            return decode_mei_seek(*source, 5, flags, queue, cancel);
        }, reserve_video());
        check(newer > old, "replacement generation");
        superseded_gate->release.store(true, std::memory_order_release);
        receive(video, newer, [&](auto &event) {
            check(event.value->status == MeiBatch::Status::Ready && event.value->frames.front().index == 5,
                  "replacement B after the second I was not selected");
            emit_surface("replacement", 5, 5, event.value->frames.front().pixels);
        });
        check(!video.consume(old, [](auto &) {}), "superseded group published stale LOT result");
    }
    Bytes{}.swap(anchor);
    held_frame.reset();

    receive(audio, audio_generation, [&](auto &event) {
        const auto &pcm = *event.value;
        const auto count = metadata.declared_samples;
        check(pcm.size() == count * 2u, "PCM worker output did not respect declared length");
        if (count == 0) {
            std::cout << "{\"route\":\"silent\",\"bytes\":0}\n";
            return;
        }
        check(metadata.sample_rate == 32000 && count == 11200 && metadata.channels == 1,
              "pinned SDK PCM profile");
        std::cout << "{\"route\":\"pcm\",\"samples\":" << count << ",\"sha256\":\"" << sha(view(pcm)) << "\"}\n";
        // These are views into the completed, independently checked worker
        // decode; not a claim of lapped/chunk resume or device sample time.
        for (const unsigned sample : {0, 1599, 1600, 4799, 4800, 7999, 8000, 9600, 11199, 11200}) {
            const auto n = std::min<unsigned>(64, count - sample);
            std::cout << "{\"route\":\"pcm-window\",\"sample\":" << sample << ",\"count\":" << n
                      << ",\"sha256\":\"" << sha({pcm.data() + 2 * sample, 2 * n}) << "\"}\n";
        }
    });
    check(video.idle() && audio.idle() && budget.snapshot().total == retained_source,
          "completed and cancelled operations must return to the owned source peak");
    source.reset();
    movie.reset();
    const auto peak = budget.snapshot();
    check(peak.total == 0, "last guarded source owner retained bytes");
    std::cout << "{\"route\":\"admission\",\"high_water\":" << peak.high_water
              << ",\"limit\":" << peak.limit << ",\"refusals\":" << peak.refused << ",\"source_count\":1}\n";
} catch (const std::exception &error) {
    std::cerr << "LOT worker witness: " << error.what() << '\n';
    return 1;
}
