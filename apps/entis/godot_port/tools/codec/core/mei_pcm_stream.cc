// SPDX-License-Identifier: GPL-3.0-or-later
#include "mei_pcm_stream.h"

#include "dec/entis/audio/lossless.h"
#include "dec/entis/audio/lossy.h"

#include <algorithm>
#include <stdexcept>

namespace yzk::codec {
namespace {

namespace audio = au::dec::entis::audio;
namespace entis = au::dec::entis;

std::uint32_t u32le(const std::uint8_t *data) {
    std::uint32_t value = 0;
    for (unsigned byte = 0; byte < 4; ++byte)
        value |= static_cast<std::uint32_t>(data[byte]) << (8 * byte);
    return value;
}

std::unique_ptr<audio::BaseAudioDecoder> make_decoder(const audio::MioHeader &header) {
    switch (header.transformation) {
        case entis::common::Transformation::Lossless:
            return std::make_unique<audio::LosslessAudioDecoder>(header);
        case entis::common::Transformation::Lot:
        case entis::common::Transformation::LotMss:
            return std::make_unique<audio::LossyAudioDecoder>(header);
        default:
            throw std::logic_error("Unsupported prepared Entis transform.");
    }
}

} // namespace

struct MeiPcmStream::State {
    struct Record {
        MioChunkPcmRange input;
        std::uint64_t first_frame;
        std::size_t restart_index;
    };
    struct Pending {
        au::bstr bytes;
        std::uint64_t offset_frames;
    };
    struct SeekProgress {
        std::uint64_t frame;
        std::size_t target_chunk;
        std::size_t next_chunk;
        PcmWarmup warmup;
        std::unique_ptr<audio::BaseAudioDecoder> decoder;
    };
    std::unique_ptr<SeekProgress> seeking;
    std::shared_ptr<const ImmutableMeiSource> source;
    audio::MioHeader header{};
    std::vector<Record> chunks;
    std::unique_ptr<audio::BaseAudioDecoder> decoder;
    std::unique_ptr<Pending> pending;
    std::size_t chunk = 0;
    std::uint64_t position = 0;
    std::uint64_t budget = 0;
    bool failed = false;

    au::bstr decode(audio::BaseAudioDecoder &context, std::size_t at) const {
        const auto &record = chunks.at(at).input;
        const auto view = source->view();
        if (record.compressed_offset > view.size || record.compressed_bytes > view.size - record.compressed_offset)
            throw std::logic_error("Prepared Entis audio range is outside its immutable source.");
        const audio::MioChunk packet{record.version, record.initial, record.samples,
            au::bstr(view.data + record.compressed_offset, record.compressed_bytes)};
        auto output = context.process_chunk(packet);
        if (output.size() != record.padded_bytes || record.declared_bytes > output.size())
            throw std::runtime_error("Entis audio chunk output length differs from preflight.");
        return output;
    }
};

MeiPcmStream::~MeiPcmStream() = default;
MeiPcmStream::MeiPcmStream(std::unique_ptr<State> state) : state_(std::move(state)) {}

std::uint64_t MeiPcmStream::estimate_reservation(std::size_t source_bytes, const MeiIndexMetadata &index) noexcept {
    // Include source, inspected record table and persistent stream restart
    // index, decoded & pending blocks, codec scratch, and two simultaneous
    // predictors during an exact transactional seek.
    const auto &estimate = index.audio_estimate;
    const auto one_decoder = estimate.max_decoded_chunk_bytes * 9
        + estimate.max_compressed_chunk_bytes * 3 + (1ULL << 20);
    return source_bytes + index.metadata_estimate_bytes
        + estimate.pcm_ranges.size() * sizeof(State::Record) + one_decoder * 2;
}

Result<std::unique_ptr<MeiPcmStream>> MeiPcmStream::open(
    std::shared_ptr<const ImmutableMeiSource> source, std::uint64_t budget_bytes) noexcept try {
    if (!source || source->view().size >= budget_bytes)
        return {{}, {ErrorCode::exhausted, "MEI stream source exceeds its reservation."}};
    const auto view = source->view();
    const auto index = detail::inspect_mei_for_native_playback(view);
    if (!index)
        return {{}, index.status};
    const auto &estimate = index.value.audio_estimate;
    if ((index.value.bits_per_sample != 8 && index.value.bits_per_sample != 16)
        || estimate.sound_info_offset > view.size || view.size - estimate.sound_info_offset < 40)
        return {{}, {ErrorCode::unsupported, "MEI PCM stream requires unsigned PCM8 or signed PCM16."}};

    const auto peak = estimate_reservation(view.size, index.value);
    if (peak > budget_bytes)
        return {{}, {ErrorCode::exhausted, "MEI stream exceeds its decoder reservation."}};

    auto state = std::make_unique<State>();
    state->source = std::move(source);
    state->budget = peak;
    const auto *info = view.data + estimate.sound_info_offset;
    state->header = {u32le(info), static_cast<entis::common::Transformation>(u32le(info + 4)),
        static_cast<entis::common::Architecture>(u32le(info + 8)), index.value.channels,
        index.value.sample_rate, u32le(info + 20), estimate.subband_degree,
        index.value.declared_samples, u32le(info + 32), index.value.bits_per_sample};
    state->chunks.reserve(estimate.pcm_ranges.size());
    std::size_t last_initial = 0;
    std::uint64_t position = 0;
    for (std::size_t i = 0; i < estimate.pcm_ranges.size(); ++i) {
        const auto &range = estimate.pcm_ranges[i];
        if (range.initial)
            last_initial = i;
        state->chunks.push_back({range, position, last_initial});
        position += range.samples;
    }
    if (position != state->header.sample_count || state->chunks.empty())
        return {{}, {ErrorCode::invalid_input, "MEI stream sample ranges are not contiguous."}};
    state->decoder = make_decoder(state->header);
    return {std::unique_ptr<MeiPcmStream>(new MeiPcmStream(std::move(state))), {}};
} catch (const std::bad_alloc &) {
    return {{}, {ErrorCode::allocation_failure, "Cannot allocate MEI stream state."}};
} catch (const std::exception &error) {
    return {{}, {ErrorCode::internal_error, error.what()}};
} catch (...) {
    return {{}, {ErrorCode::internal_error, "Unknown MEI stream initialization error."}};
}

MeiPcmFormat MeiPcmStream::format() const noexcept {
    return {state_->header.sample_count, state_->header.channel_count, state_->header.sample_rate,
        state_->header.bits_per_sample == 8 ? MeiPcmEncoding::u8 : MeiPcmEncoding::s16le};
}

std::uint64_t MeiPcmStream::next_frame() const noexcept { return state_->position; }
std::uint64_t MeiPcmStream::accounted_bytes() const noexcept { return state_->budget; }

Result<PcmPull> MeiPcmStream::pull(PcmStreamSink output, PcmStreamCancel cancel) noexcept try {
    if (cancel.requested())
        return {PcmPull::cancelled, {}};
    if (!output.take)
        return {{}, {ErrorCode::invalid_input, "MEI stream output sink missing."}};
    if (state_->failed)
        return {{}, {ErrorCode::internal_error, "MEI stream requires a successful seek after a failure."}};
    if (state_->chunk < state_->chunks.size()) {
        const auto &record = state_->chunks[state_->chunk];
        // Decode at most once per block, even when the consumer retries
        // after a full ring. Decoder prediction and EOF are never rolled back.
        if (!state_->pending)
            state_->pending = std::make_unique<State::Pending>(
                State::Pending{state_->decode(*state_->decoder, state_->chunk), 0});
        if (cancel.requested())
            return {PcmPull::cancelled, {}};
        const auto offset = state_->pending->offset_frames;
        const auto count = record.input.samples - offset;
        if (count != 0) {
            const auto stride = format().channels * format().bytes_per_sample();
            const auto *pcm = state_->pending->bytes.get<const std::uint8_t>();
            const MeiPcmBlock block{record.first_frame + offset, count,
                {pcm + offset * stride, static_cast<std::size_t>(count) * stride}};
            if (!output.take(output.state, block))
                return {PcmPull::back_pressure, {}};
        }
        state_->position = record.first_frame + record.input.samples;
        ++state_->chunk;
        state_->pending.reset();
        // Empty control packets advance codec state, never timeline. Yield
        // control to the scheduler instead of decoding arbitrary runs.
        return {count != 0 ? PcmPull::delivered : PcmPull::advanced_without_pcm, {}};
    }
    return {PcmPull::end, {}};
} catch (const std::bad_alloc &) {
    state_->failed = true;
    return {{}, {ErrorCode::allocation_failure, "Cannot allocate next MEI audio chunk."}};
} catch (const std::exception &error) {
    state_->failed = true;
    return {{}, {ErrorCode::internal_error, error.what()}};
} catch (...) {
    state_->failed = true;
    return {{}, {ErrorCode::internal_error, "Unknown MEI audio stream error."}};
}

Result<PcmSeek> MeiPcmStream::seek(std::uint64_t frame, std::size_t max_preroll_chunks,
                                  PcmStreamCancel cancel, PcmWarmup warmup) noexcept try {
    discard_seek();
    if (frame > state_->header.sample_count)
        return {{}, {ErrorCode::invalid_input, "MEI audio seek is beyond the declared end."}};
    if (cancel.requested())
        return {PcmSeek::cancelled, {}};
    if (frame == state_->header.sample_count) {
        // End is a cursor only: it cannot synthesize a PCM block.
        state_->pending.reset();
        state_->chunk = state_->chunks.size();
        state_->position = frame;
        state_->failed = false;
        return {PcmSeek::positioned, {}};
    }
    const auto location = std::upper_bound(state_->chunks.begin(), state_->chunks.end(), frame,
        [](auto target, const auto &chunk) { return target < chunk.first_frame + chunk.input.samples; });
    if (location == state_->chunks.end())
        return {{}, {ErrorCode::invalid_input, "MEI audio seek has no declared sample range."}};
    const auto target = static_cast<std::size_t>(location - state_->chunks.begin());
    const auto first = warmup == PcmWarmup::validated_initializers ? location->restart_index : 0;
    if (target - first > max_preroll_chunks)
        return {{}, {ErrorCode::exhausted, "MEI audio seek exceeds its pre-roll limit."}};
    auto fresh = make_decoder(state_->header);
    for (std::size_t prev = first; prev < target; ++prev) {
        if (cancel.requested())
            return {PcmSeek::cancelled, {}};
        state_->decode(*fresh, prev);
    }
    if (cancel.requested())
        return {PcmSeek::cancelled, {}};
    auto staged = std::make_unique<State::Pending>(
        State::Pending{state_->decode(*fresh, target), frame - location->first_frame});
    if (cancel.requested())
        return {PcmSeek::cancelled, {}};
    // Atomic with respect to the sole worker owner. No old PCM is relabeled
    // to a new cursor; failure or cancellation leaves every field unchanged.
    state_->pending = std::move(staged);
    state_->decoder = std::move(fresh);
    state_->chunk = target;
    state_->position = frame;
    state_->failed = false;
    return {PcmSeek::positioned, {}};
} catch (const std::bad_alloc &) {
    return {{}, {ErrorCode::allocation_failure, "Cannot allocate MEI seek predictor."}};
} catch (const std::exception &error) {
    return {{}, {ErrorCode::internal_error, error.what()}};
} catch (...) {
    return {{}, {ErrorCode::internal_error, "Unknown MEI audio seek error."}};
}

void MeiPcmStream::discard_seek() noexcept {
    state_->seeking.reset();
}

Result<PcmSeek> MeiPcmStream::seek_step(std::uint64_t frame, std::size_t chunk_budget,
                                      PcmStreamCancel cancel, PcmWarmup warmup) noexcept try {
    if (chunk_budget == 0 || frame > state_->header.sample_count) {
        discard_seek();
        return {{}, {ErrorCode::invalid_input, "MEI PCM seek step is outside its declared interval."}};
    }
    if (cancel.requested()) {
        discard_seek();
        return {PcmSeek::cancelled, {}};
    }
    if (frame == state_->header.sample_count)
        return seek(frame, 0, cancel, warmup);

    auto &staged = state_->seeking;
    if (!staged || staged->frame != frame || staged->warmup != warmup) {
        discard_seek(); // Do not admit three predictors by constructing first.
        const auto location = std::upper_bound(state_->chunks.begin(), state_->chunks.end(), frame,
            [](auto target, const auto &chunk) { return target < chunk.first_frame + chunk.input.samples; });
        if (location == state_->chunks.end())
            return {{}, {ErrorCode::invalid_input, "MEI PCM seek has no declared sample interval."}};
        const auto target = static_cast<std::size_t>(location - state_->chunks.begin());
        const auto first = warmup == PcmWarmup::validated_initializers ? location->restart_index : 0;
        staged = std::make_unique<State::SeekProgress>(
            State::SeekProgress{frame, target, first, warmup, make_decoder(state_->header)});
    }
    for (std::size_t count = 0; count < chunk_budget; ++count) {
        if (cancel.requested()) {
            discard_seek();
            return {PcmSeek::cancelled, {}};
        }
        const auto at = staged->next_chunk;
        auto decoded = state_->decode(*staged->decoder, at);
        if (cancel.requested()) {
            discard_seek();
            return {PcmSeek::cancelled, {}};
        }
        if (at == staged->target_chunk) {
            auto first_packet = std::make_unique<State::Pending>(
                State::Pending{std::move(decoded), frame - state_->chunks[at].first_frame});
            state_->pending = std::move(first_packet);
            state_->decoder = std::move(staged->decoder);
            state_->position = frame;
            state_->chunk = at;
            state_->failed = false;
            discard_seek();
            return {PcmSeek::positioned, {}};
        }
        ++staged->next_chunk;
    }
    return {PcmSeek::pending, {}};
} catch (const std::bad_alloc &) {
    discard_seek();
    return {{}, {ErrorCode::allocation_failure, "Cannot allocate the staged MEI PCM predictor."}};
} catch (const std::exception &error) {
    discard_seek();
    return {{}, {ErrorCode::internal_error, error.what()}};
} catch (...) {
    discard_seek();
    return {{}, {ErrorCode::internal_error, "MEI PCM seek failed."}};
}

} // namespace yzk::codec
