// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include "container.h"

#include <memory>
#include <utility>

namespace yzk::codec {

// A genuinely immutable shared source. Taking ownership creates a single
// allocation for audio and video clients rather than a wrapped MIO copy.
class ImmutableMeiSource final {
public:
    explicit ImmutableMeiSource(std::vector<std::uint8_t> bytes) : bytes_(std::move(bytes)) {}
    ByteView view() const noexcept { return {bytes_.data(), bytes_.size()}; }

private:
    const std::vector<std::uint8_t> bytes_;
};

enum class MeiPcmEncoding : std::uint8_t { u8, s16le };

struct MeiPcmFormat {
    std::uint64_t frames = 0; // Samples per channel.
    std::uint32_t channels = 0;
    std::uint32_t sample_rate = 0;
    MeiPcmEncoding encoding = MeiPcmEncoding::s16le;
    std::size_t bytes_per_sample() const noexcept {
        return encoding == MeiPcmEncoding::u8 ? 1 : 2;
    }
};

struct MeiPcmBlock {
    std::uint64_t first_frame = 0;
    std::uint64_t frame_count = 0;
    // Source-native unsigned PCM8 or signed little-endian PCM16, according
    // to the stream format. Valid only during the consume callback.
    ByteView interleaved;
};

struct PcmStreamSink {
    bool (*take)(void *, const MeiPcmBlock &) = nullptr;
    void *state = nullptr;
};

struct PcmStreamCancel {
    bool (*poll)(const void *) noexcept = nullptr;
    const void *state = nullptr;
    bool requested() const noexcept { return poll && poll(state); }
};

// One pull performs no more than one bounded native chunk decode.
enum class PcmPull { delivered, advanced_without_pcm, back_pressure, end, cancelled };
enum class PcmSeek { positioned, cancelled, pending };
enum class PcmWarmup { from_start, validated_initializers };

// Single-owner decoder state. No engine objects or audio callback overhead.
// Storage accounts for source, indexed chunks and two decoder states during
// a transactional seek. The consumer's ring/device memory is separately owned.
class MeiPcmStream final {
public:
    // Conservative bound for a neutral decoder provided metadata obtained
    // by inspecting this exact immutable source. Consumers' output buffers
    // and any other concurrently running decode need a separate charge.
    static std::uint64_t estimate_reservation(std::size_t source_bytes, const MeiIndexMetadata &index) noexcept;
    static Result<std::unique_ptr<MeiPcmStream>> open(
        std::shared_ptr<const ImmutableMeiSource> source, std::uint64_t budget_bytes) noexcept;
    ~MeiPcmStream();
    MeiPcmStream(const MeiPcmStream &) = delete;
    MeiPcmStream &operator=(const MeiPcmStream &) = delete;

    MeiPcmFormat format() const noexcept;
    std::uint64_t next_frame() const noexcept;
    std::uint64_t accounted_bytes() const noexcept;
    Result<PcmPull> pull(PcmStreamSink output, PcmStreamCancel cancel = {}) noexcept;
    // An exact-frame seek (or the declared end) rebuilds from the start by
    // default. A caller with byte-parity evidence for its sources may use
    // authored initializers instead. Relative budget limits pre-roll.
    Result<PcmSeek> seek(std::uint64_t frame, std::size_t max_preroll_chunks,
                        PcmStreamCancel cancel = {}, PcmWarmup warmup = PcmWarmup::from_start) noexcept;

    // Advance a transactional seek by at most this many native chunks.
    // Pending owns only a predictor and source cursor; live output is
    // unchanged until the requested sample is ready. Never use PCM-sized
    // storage. The caller cancels or advances this one pending seek.
    Result<PcmSeek> seek_step(std::uint64_t frame, std::size_t chunk_budget,
                            PcmStreamCancel cancel = {},
                            PcmWarmup warmup = PcmWarmup::from_start) noexcept;
    void discard_seek() noexcept;

private:
    struct State;
    explicit MeiPcmStream(std::unique_ptr<State> state);
    std::unique_ptr<State> state_;
};

} // namespace yzk::codec
