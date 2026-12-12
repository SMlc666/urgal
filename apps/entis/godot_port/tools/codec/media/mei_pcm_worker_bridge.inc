// SPDX-License-Identifier: GPL-3.0-or-later
// Only this bridge converts neutral packets into Godot values.
using yzk::media::PcmMessage;
using yzk::media::PcmPacket;
using yzk::media::PcmPumpState;
using yzk::media::PcmPumpWorker;
using yzk::media::kPacketFrameLimit;
using yzk::media::kPcmNativeBudget;


class YzkMeiPcmReader final : public RefCounted {
    GDCLASS(YzkMeiPcmReader, RefCounted)
    std::shared_ptr<PcmPumpState> native_ = std::make_shared<PcmPumpState>();
    std::unique_ptr<PcmPumpWorker> worker_;

protected:
    static void _bind_methods() {
        ClassDB::bind_method(D_METHOD("queue_open", "filename"), &YzkMeiPcmReader::queue_open);
        ClassDB::bind_method(D_METHOD("queue_read", "epoch", "seek_frame", "qualified_initializers",
            "max_frames"), &YzkMeiPcmReader::queue_read);
        ClassDB::bind_method(D_METHOD("poll", "request"), &YzkMeiPcmReader::poll);
        ClassDB::bind_method(D_METHOD("pack_pcm16_stereo", "pcm", "channels"),
            &YzkMeiPcmReader::pack_pcm16_stereo);
        ClassDB::bind_method(D_METHOD("cancel"), &YzkMeiPcmReader::cancel);
        ClassDB::bind_method(D_METHOD("is_idle"), &YzkMeiPcmReader::is_idle);
    }

public:
    int64_t queue_open(const String &filename) try {
        if (filename.is_empty() || worker_)
            return -1;
        auto admitted = process_media_budget().acquire(charge(MediaBytes::scratch, kPcmNativeBudget));
        if (!admitted) return kProcessBudgetBusy;
        native_->lease = std::move(*admitted);
        worker_ = std::make_unique<PcmPumpWorker>(kPcmNativeBudget);
        const CharString utf8 = filename.utf8();
        return static_cast<int64_t>(worker_->submit(kPcmNativeBudget,
            [state = native_, path = std::string(utf8.get_data(), static_cast<std::size_t>(utf8.length()))]
            (const auto &cancel) {
                const media::CodecLaneScope lane;
                return state->open(path, cancel);
            }));
    } catch (...) {
        return -1;
    }

    int64_t queue_open_shared(std::shared_ptr<const yzk::codec::ImmutableMeiSource> source, uint64_t reservation) try {
        if (!source || worker_ || reservation >= kPcmNativeBudget || reservation < source->view().size)
            return -1;
        const auto own_bytes = reservation - source->view().size + (1U << 20);
        auto admitted = process_media_budget().acquire(charge(MediaBytes::scratch, std::max(own_bytes, kIndexAllowance)));
        if (!admitted) return kProcessBudgetBusy;
        native_->lease = std::move(*admitted);
        worker_ = std::make_unique<PcmPumpWorker>(kPcmNativeBudget);
        return static_cast<int64_t>(worker_->submit(kPcmNativeBudget,
            [state = native_, source = std::move(source)](const auto &cancel) {
                const media::CodecLaneScope lane;
                return state->open_shared(source, cancel);
            }));
    } catch (...) {
        return -1;
    }

    int64_t queue_read(int64_t epoch, int64_t seek_frame, bool qualified, int64_t max_frames) try {
        if (!worker_ || epoch <= 0 || seek_frame < -1 || max_frames <= 0 ||
             static_cast<uint64_t>(max_frames) > kPacketFrameLimit)
            return -1;
        if (!worker_->idle())
            return 0;
        return static_cast<int64_t>(worker_->submit(kPcmNativeBudget,
            [state = native_, epoch = static_cast<uint64_t>(epoch), seek_frame, qualified,
             frames = static_cast<std::size_t>(max_frames)]
            (const auto &cancel) {
                const media::CodecLaneScope lane;
                return state->next(epoch, seek_frame, qualified, frames, cancel);
            }));
    } catch (...) {
        return -1;
    }

    Dictionary poll(int64_t request) try {
        Dictionary result;
        result["status"] = "pending";
        if (request <= 0 || !worker_)
            return result;
        worker_->consume(static_cast<uint64_t>(request), [&](const auto &event) {
            if (event.failure)
                std::rethrow_exception(event.failure);
            if (!event.value) {
                result["status"] = "error";
                result["error"] = "No PCM result.";
                return;
            }
            const auto &packet = *event.value;
            result["epoch"] = static_cast<int64_t>(packet.epoch);
            result["first_frame"] = static_cast<int64_t>(packet.first_frame);
            switch (packet.kind) {
                case PcmMessage::opened:
                    result["status"] = "opened";
                    result["frames"] = static_cast<int64_t>(packet.format.frames);
                    result["sample_rate"] = static_cast<int64_t>(packet.format.sample_rate);
                    result["channels"] = static_cast<int64_t>(packet.format.channels);
                    result["reserved_bytes"] = static_cast<int64_t>(packet.reserved_bytes);
                    break;
                case PcmMessage::samples:
                    result["status"] = "samples";
                    result["pcm"] = copy_packed_output(packet.pcm.data(), packet.pcm.size());
                    break;
                case PcmMessage::end: result["status"] = "end"; break;
                case PcmMessage::progress: result["status"] = "progress"; break;
                case PcmMessage::seek_progress: result["status"] = "seek_progress"; break;
                case PcmMessage::cancelled: result["status"] = "cancelled"; break;
                case PcmMessage::error:
                    result["status"] = "error";
                    result["error"] = String::utf8(packet.error.c_str());
                    break;
            }
        });
        return result;
    } catch (const std::exception &error) {
        Dictionary result;
        result["status"] = "error";
        result["error"] = String::utf8(error.what());
        return result;
    } catch (...) {
        Dictionary result;
        result["status"] = "error";
        result["error"] = "Unknown experimental PCM error.";
        return result;
    }

    // Main-thread sink conversion only. It does not queue worker work,
    // change the accepted PCM bytes, or own any packet/ring lifetime.
    PackedVector2Array pack_pcm16_stereo(const PackedByteArray &pcm, int64_t channels) const {
        PackedVector2Array output;
        const auto source = bytes(pcm);
        if (channels != 1 && channels != 2)
            return output;
        const auto stride = static_cast<std::size_t>(channels) * 2;
        if (!source.data || source.size == 0 || source.size % stride != 0
            || source.size / stride > kPacketFrameLimit)
            return output;
        const auto frames = source.size / stride;
        if (output.resize(static_cast<int64_t>(frames)) != OK)
            return {};
        auto *destination = output.ptrw();
        if (!destination)
            return {};
        const auto sample = [](const uint8_t *p) {
            const int word = static_cast<int>(p[0]) + static_cast<int>(p[1]) * 256;
            const int value = word < 0x8000 ? word : word - 0x10000;
            return static_cast<real_t>(value) / static_cast<real_t>(32768);
        };
        const uint8_t *cursor = source.data;
        for (std::size_t i = 0; i < frames; ++i, cursor += stride) {
            const auto left = sample(cursor);
            destination[i] = Vector2(left, channels == 2 ? sample(cursor + 2) : left);
        }
        return output;
    }

    void cancel() {
        if (worker_)
            worker_->cancel();
    }
    bool is_idle() const { return !worker_ || worker_->idle(); }
};
