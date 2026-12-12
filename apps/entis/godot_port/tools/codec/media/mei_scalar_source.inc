// SPDX-License-Identifier: GPL-3.0-or-later
// Immutable index adapter. The scalar codec is shared with synchronous calls.
class MeiScalarSource final : public yzk::media::MeiFrameSource {
    const uint8_t *bytes_;
    const std::size_t size_;
    const std::size_t width_;
    const std::size_t height_;
    const std::vector<MeiFrameRecord> records_;

public:
    MeiScalarSource(const uint8_t *bytes, std::size_t size, std::size_t width, std::size_t height,
                    const std::vector<MeiFrameRecord> &records)
        : bytes_(bytes), size_(size), width_(width), height_(height), records_(records) {}

    const uint8_t *encoded_data() const noexcept { return bytes_; }
    std::size_t encoded_size() const noexcept { return size_; }
    std::size_t width() const noexcept { return width_; }
    std::size_t height() const noexcept { return height_; }
    std::size_t frame_count() const noexcept override { return records_.size(); }
    std::size_t frame_bytes() const noexcept override { return width_ * height_ * 4; }
    char picture_type(std::size_t index) const noexcept override { return records_[index].picture_type; }

    yzk::media::DecodedPicture decode(std::size_t index, const yzk::media::Bytes &previous,
                                       const yzk::media::Bytes &next, uint32_t flags) const override {
        return decode_with_tiles(index, previous, next, flags, {});
    }

    yzk::media::DecodedPicture decode_with_tiles(std::size_t index, const yzk::media::Bytes &previous,
        const yzk::media::Bytes &next, uint32_t flags, codec::MeiTileExecutor executor) const {
        const auto &frame = records_.at(index);
        auto decoded = codec::decode_mei_frame(
            {bytes_ + frame.offset, frame.payload_size}, width_, height_, frame,
            {previous.data(), previous.size()}, {next.data(), next.size()}, flags, executor);
        if (!decoded)
            return {{}, {}, decoded.status.message()};
        return {std::move(decoded.value.rgba), std::move(decoded.value.reference_rgba), {}};
    }
};
