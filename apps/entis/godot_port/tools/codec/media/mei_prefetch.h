// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include "decode_worker.h"
#include <memory>
#include <string>
#include <vector>

namespace yzk::media {

using Bytes = std::vector<uint8_t>;

struct DecodedPicture {
    Bytes pixels;
    // Empty means identical to display pixels, never "unavailable".
    Bytes reference;
    std::string error;
};

// Implemented by the scalar core adapter; stable immutable index and encoded
// source for this generation. The worker uses no Godot objects or methods.
class MeiFrameSource {
public:
    virtual ~MeiFrameSource() = default;
    virtual std::size_t frame_count() const noexcept = 0;
    virtual std::size_t frame_bytes() const noexcept = 0;
    virtual char picture_type(std::size_t index) const noexcept = 0;
    virtual DecodedPicture decode(std::size_t index, const Bytes &previous, const Bytes &next,
                                  uint32_t flags) const = 0;
};

struct DisplayFrame {
    std::size_t index;
    Bytes pixels;
};

struct MeiBatch {
    enum class Status : uint8_t { Ready, End, Error, Cancelled };
    Status status = Status::Error;
    std::size_t anchor_index = 0;
    Bytes anchor_pixels;
    std::vector<DisplayFrame> frames;
    std::string error;
};

using MeiWorker = DecodeWorker<MeiBatch>;
using MeiCancel = MeiWorker::Cancel;

inline MeiBatch mei_stop(MeiBatch::Status status, std::string error = {}) {
    MeiBatch result;
    result.status = status;
    result.error = std::move(error);
    return result;
}

inline MeiBatch decode_mei_group(const MeiFrameSource &source, std::size_t previous_index,
                                  const Bytes &previous, uint32_t flags, std::size_t max_queue_bytes,
                                  const MeiCancel &cancel) {
    if (source.frame_count() == 0 || previous_index >= source.frame_count() ||
        source.frame_bytes() == 0 || previous.size() != source.frame_bytes())
        return mei_stop(MeiBatch::Status::Error, "MEI group has an invalid previous reference");

    auto anchor_index = previous_index + 1;
    while (anchor_index < source.frame_count() && source.picture_type(anchor_index) == 'B') {
        if (cancel.requested())
            return mei_stop(MeiBatch::Status::Cancelled);
        ++anchor_index;
    }
    const auto size = anchor_index - previous_index;
    if (cancel.requested())
        return mei_stop(MeiBatch::Status::Cancelled);
    if (anchor_index == source.frame_count()) {
        return size == 1 ? mei_stop(MeiBatch::Status::End) :
             mei_stop(MeiBatch::Status::Error, "MEI has B-frames without a following anchor");
    }
    if (size > max_queue_bytes / source.frame_bytes())
        return mei_stop(MeiBatch::Status::Error, "MEI group exceeds display queue budget");
    if (source.picture_type(anchor_index) != 'I' && source.picture_type(anchor_index) != 'P')
        return mei_stop(MeiBatch::Status::Error, "MEI group has an invalid next picture type");

    auto anchor = source.decode(anchor_index, previous, {}, flags);
    if (!anchor.error.empty())
        return mei_stop(MeiBatch::Status::Error, std::move(anchor.error));
    if (anchor.pixels.size() != source.frame_bytes() ||
        (!anchor.reference.empty() && anchor.reference.size() != source.frame_bytes()))
        return mei_stop(MeiBatch::Status::Error, "MEI group has an invalid decoded anchor");
    // Use the backend's pre/post filtered reference, not the display pixels,
    // whenever those surfaces differ.
    MeiBatch batch;
    batch.anchor_index = anchor_index;
    batch.anchor_pixels = anchor.reference.empty() ? anchor.pixels : std::move(anchor.reference);
    batch.frames.reserve(size);
    for (auto index = previous_index + 1; index < anchor_index; ++index) {
        if (cancel.requested())
            return mei_stop(MeiBatch::Status::Cancelled);
        auto frame = source.decode(index, previous, batch.anchor_pixels, flags);
        if (!frame.error.empty())
            return mei_stop(MeiBatch::Status::Error, std::move(frame.error));
        if (frame.pixels.size() != source.frame_bytes())
            return mei_stop(MeiBatch::Status::Error, "MEI group has an invalid decoded B-frame");
        batch.frames.push_back(DisplayFrame{index, std::move(frame.pixels)});
    }
    if (cancel.requested())
        return mei_stop(MeiBatch::Status::Cancelled);
    batch.frames.push_back(DisplayFrame{anchor_index, std::move(anchor.pixels)});
    batch.status = MeiBatch::Status::Ready;
    return batch;
}

// Reconstruct the selected display and retain its already-decoded successor
// group members. The caller commits image, predictor and audio clock together.
inline MeiBatch decode_mei_seek(const MeiFrameSource &source, std::size_t target,
                                 uint32_t flags, std::size_t max_queue_bytes,
                                 const MeiCancel &cancel) {
    if (target >= source.frame_count())
        return mei_stop(MeiBatch::Status::Error, "MEI seek target is not stored");
    auto index = target;
    while (source.picture_type(index) != 'I') {
        if (cancel.requested())
            return mei_stop(MeiBatch::Status::Cancelled);
        if (index == 0)
            return mei_stop(MeiBatch::Status::Error, "MEI seek has no preceding I-frame");
        --index;
    }
    if (cancel.requested())
        return mei_stop(MeiBatch::Status::Cancelled);
    auto current = source.decode(index, {}, {}, flags);
    if (!current.error.empty())
        return mei_stop(MeiBatch::Status::Error, std::move(current.error));
    if (current.pixels.size() != source.frame_bytes() ||
        (!current.reference.empty() && current.reference.size() != source.frame_bytes()))
        return mei_stop(MeiBatch::Status::Error, "MEI seek obtained an invalid initial picture");
    auto reference = current.reference.empty() ? current.pixels : std::move(current.reference);
    if (index == target) {
        MeiBatch batch;
        batch.status = MeiBatch::Status::Ready;
        batch.anchor_index = index;
        batch.anchor_pixels = std::move(reference);
        batch.frames.push_back(DisplayFrame{index, std::move(current.pixels)});
        return batch;
    }
    // Keep only the predictor when decoding subsequent GOPs.
    Bytes{}.swap(current.pixels);

    while (index < target) {
        auto batch = decode_mei_group(source, index, reference, flags, max_queue_bytes, cancel);
        if (batch.status == MeiBatch::Status::End)
            return mei_stop(MeiBatch::Status::Error, "MEI reached EOF during seek");
        if (batch.status != MeiBatch::Status::Ready)
            return batch;
        if (batch.anchor_index >= target) {
            batch.frames.erase(batch.frames.begin(),
                batch.frames.begin() + static_cast<std::ptrdiff_t>(target - index - 1));
            return batch;
        }
        index = batch.anchor_index;
        reference = std::move(batch.anchor_pixels);
    }
    return mei_stop(MeiBatch::Status::Error, "MEI seek target could not be resolved");
}

} // namespace yzk::media
