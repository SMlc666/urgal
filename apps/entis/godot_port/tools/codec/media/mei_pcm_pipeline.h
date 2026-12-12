// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include "decode_worker.h"
#include "../core/mei_pcm_stream.h"
#include <algorithm>
#include <chrono>
#include <cstdint>
#include <filesystem>
#include <fstream>
#include <memory>
#include <string>
#include <vector>

namespace yzk::media {


enum class PcmMessage { opened, samples, progress, seek_progress, end, error, cancelled };

struct PcmPacket {
    PcmMessage kind = PcmMessage::error;
    uint64_t epoch = 0;
    uint64_t first_frame = 0;
    yzk::codec::MeiPcmFormat format;
    std::vector<uint8_t> pcm;
    std::string error;
    uint64_t reserved_bytes = 0;
};

using PcmPumpWorker = yzk::media::DecodeWorker<PcmPacket>;
inline constexpr std::size_t kPcmNativeBudget = 128U * 1024U * 1024U;
inline constexpr std::size_t kPacketFrameLimit = 2048;
inline constexpr std::size_t kChunksPerSeekStep = 32;
inline constexpr std::size_t kPcmChunkBytes = 512U << 10;
inline constexpr std::size_t kReadPumpChunks = 128;
inline constexpr std::size_t kPcmPendingBytes = kPcmChunkBytes + 4 * kPacketFrameLimit;


inline PcmPacket pcm_error(std::string message) {
    PcmPacket result;
    result.error = std::move(message);
    return result;
}

inline PcmPacket pcm_control(PcmMessage kind, uint64_t epoch = 0, uint64_t first = 0) {
    PcmPacket result;
    result.kind = kind;
    result.epoch = epoch;
    result.first_frame = first;
    return result;
}

struct PcmPumpState {
    // Optional for standalone codec clients. The Godot adapter admits this
    // lease before starting the worker; its lifetime covers retirement.
    MediaBudget::Lease lease;
    std::unique_ptr<yzk::codec::MeiPcmStream> reader;
    std::vector<uint8_t> pending;
    std::size_t offset = 0;
    uint64_t first = 0;
    uint64_t epoch = 0;
    uint64_t staged_epoch = 0;
    std::size_t source_stride = 0;

    PcmPacket open(const std::string &filename, const PcmPumpWorker::Cancel &cancel) {
        std::ifstream file(std::filesystem::u8path(filename), std::ios::binary | std::ios::ate);
        const auto length = file.tellg();
        if (length < 64 || static_cast<uint64_t>(length) >= kPcmNativeBudget)
            return pcm_error("PCM source cannot be opened as a bounded loose file.");
        std::vector<uint8_t> bytes(static_cast<std::size_t>(length));
        file.seekg(0);
        for (std::size_t pos = 0; pos < bytes.size();) {
            if (cancel.requested())
                return pcm_control(PcmMessage::cancelled);
            const auto block = std::min<std::size_t>(bytes.size() - pos, 1U << 20);
            file.read(reinterpret_cast<char *>(bytes.data() + pos), static_cast<std::streamsize>(block));
            if (!file)
                return pcm_error("PCM file changed while reading.");
            pos += block;
        }
        if (file.peek() != std::char_traits<char>::eof() || file.bad())
            return pcm_error("PCM file length changed while reading.");
        auto immutable = std::make_shared<const yzk::codec::ImmutableMeiSource>(std::move(bytes));
        return open_shared(std::move(immutable), cancel, false);
    }

    PcmPacket open_shared(std::shared_ptr<const yzk::codec::ImmutableMeiSource> source,
                          const PcmPumpWorker::Cancel &cancel, bool source_is_shared = true) {
        const auto source_bytes = source ? source->view().size : 0;
        auto opened = yzk::codec::MeiPcmStream::open(std::move(source), kPcmNativeBudget - (1U << 20));
        if (!opened)
            return pcm_error(opened.status.message());
        if (cancel.requested())
            return pcm_control(PcmMessage::cancelled);
        auto outcome = pcm_control(PcmMessage::opened);
        outcome.format = opened.value->format();
        // Include retained/sliced transport payload in addition to core scratch.
        outcome.reserved_bytes = opened.value->accounted_bytes() + (1U << 20);
        if (outcome.format.channels < 1 || outcome.format.channels > 2)
            return pcm_error("PCM generator prototype requires mono or stereo media.");
        const uint64_t local_source = source_is_shared ? 0 : source_bytes;
        if (lease && !lease.resize({local_source, outcome.reserved_bytes - source_bytes, 0, 0}))
            return pcm_error("Process media working-set budget is occupied.");
        pending.reserve(kPcmPendingBytes);
        reader = std::move(opened.value);
        source_stride = outcome.format.channels * outcome.format.bytes_per_sample();
        return outcome;
    }

    PcmPacket next(uint64_t new_epoch, int64_t seek_frame, bool qualified, std::size_t frames,
                   const PcmPumpWorker::Cancel &cancel) {
        using namespace yzk::codec;
        if (!reader)
            return pcm_error("PCM source is not ready.");
        if (frames == 0 || frames > kPacketFrameLimit)
            return pcm_error("PCM transfer exceeds the bounded packet size.");
        const PcmStreamCancel hook{[](const void *state) noexcept {
            return static_cast<const PcmPumpWorker::Cancel *>(state)->requested();
        }, &cancel};
        if (seek_frame >= 0) {
            if (new_epoch <= epoch)
                return pcm_error("Cannot seek a retired PCM epoch.");
            if (staged_epoch != new_epoch) {
                reader->discard_seek();
                staged_epoch = new_epoch;
            }
            const auto positioned = reader->seek_step(static_cast<uint64_t>(seek_frame), kChunksPerSeekStep, hook,
                qualified ? PcmWarmup::validated_initializers : PcmWarmup::from_start);
            if (!positioned) {
                staged_epoch = 0;
                return pcm_error(positioned.status.message());
            }
            if (positioned.value == PcmSeek::cancelled) {
                staged_epoch = 0;
                return pcm_control(PcmMessage::cancelled, new_epoch);
            }
            if (positioned.value == PcmSeek::pending)
                return pcm_control(PcmMessage::seek_progress, new_epoch, static_cast<uint64_t>(seek_frame));
            epoch = new_epoch;
            staged_epoch = 0;
            pending.clear();
            offset = 0;
        } else {
            if (epoch != new_epoch)
                return pcm_error("PCM epoch needs a committed initial timestamp.");
            if (staged_epoch != 0) {
                reader->discard_seek();
                staged_epoch = 0;
            }
        }
        const auto target_bytes = frames * source_stride;
        if (pending.size() - offset < target_bytes && offset != 0) {
            first += offset / source_stride;
            pending.erase(pending.begin(), pending.begin() + offset);
            offset = 0;
        }
        // Source containers may have many tiny, individually initialized
        // chunks. Consolidate a bounded read on the worker so scheduling
        // one request per game frame doesn't turn 8 kHz into silence.
        // Compaction touches at most the unpublished prefix of one packet.
        const auto append = [](void *state, const MeiPcmBlock &block) {
            auto &pump = *static_cast<PcmPumpState *>(state);
            if (block.interleaved.size > kPcmChunkBytes ||
                block.interleaved.size > kPcmPendingBytes - pump.pending.size() ||
                block.interleaved.size == 0 ||
                block.interleaved.size % pump.source_stride != 0)
                throw std::runtime_error("PCM chunk does not fit the bounded queued packet.");
            if (pump.pending.empty())
                pump.first = block.first_frame;
            else if (block.first_frame != pump.first + pump.pending.size() / pump.source_stride)
                throw std::runtime_error("PCM source delivery was not contiguous.");
            pump.pending.insert(pump.pending.end(), block.interleaved.data,
                                block.interleaved.data + block.interleaved.size);
            return true;
        };
        using namespace std::chrono;
        const auto deadline = steady_clock::now() + milliseconds(3);
        bool reached_end = false;
        for (std::size_t work = 0; pending.size() - offset < target_bytes && work < kReadPumpChunks; ++work) {
            if (cancel.requested())
                return pcm_control(PcmMessage::cancelled, epoch);
            if (work >= 8 && steady_clock::now() >= deadline)
                break;
            const auto pulled = reader->pull({append, this}, hook);
            if (!pulled)
                return pcm_error(pulled.status.message());
            if (pulled.value == PcmPull::cancelled)
                return pcm_control(PcmMessage::cancelled, epoch);
            if (pulled.value == PcmPull::end) {
                reached_end = true;
                break;
            }
            if (pulled.value != PcmPull::delivered && pulled.value != PcmPull::advanced_without_pcm)
                return pcm_error("PCM sink did not receive the requested decoder block.");
        }
        // A cancelled request leaves gathered samples owned by the same
        // epoch. A replacement seek explicitly discards them above.
        if (cancel.requested())
            return pcm_control(PcmMessage::cancelled, epoch);
        if (pending.size() == offset)
            return pcm_control(reached_end ? PcmMessage::end : PcmMessage::progress, epoch, reader->next_frame());
        auto packet = pcm_control(PcmMessage::samples, epoch, first + offset / source_stride);
        const auto count = std::min(pending.size() - offset, frames * source_stride);
        const auto *data = pending.data() + offset;
        if (reader->format().encoding == MeiPcmEncoding::u8) {
            // Exact zero-centered expansion: (u8 - 128) * 256. Keep the
            // decoded chunk in unsigned source bytes; only expand this
            // already bounded interleaved packet for the signed-PCM mixer.
            packet.pcm.resize(count * 2);
            for (std::size_t i = 0; i < count; ++i) {
                packet.pcm[2 * i] = 0;
                packet.pcm[2 * i + 1] = static_cast<uint8_t>(data[i] ^ 0x80u);
            }
        } else {
            packet.pcm.assign(data, data + count);
        }
        offset += count;
        return packet;
    }
};

} // namespace yzk::media
