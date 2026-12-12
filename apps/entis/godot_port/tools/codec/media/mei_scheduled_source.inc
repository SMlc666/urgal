// SPDX-License-Identifier: GPL-3.0-or-later
// A request-local view of an immutable movie; policy and leases never enter
// the cached index or transfer back to the Godot thread.
class MeiScheduledSource final : public yzk::media::MeiFrameSource {
    const MeiScalarSource &source_;
    const bool enabled_, budget_headroom_;

public:
    MeiScheduledSource(const MeiScalarSource &source, bool enabled, bool budget_headroom)
        : source_(source), enabled_(enabled), budget_headroom_(budget_headroom) {}
    std::size_t frame_count() const noexcept override { return source_.frame_count(); }
    std::size_t frame_bytes() const noexcept override { return source_.frame_bytes(); }
    char picture_type(std::size_t index) const noexcept override { return source_.picture_type(index); }

    yzk::media::DecodedPicture decode(std::size_t index, const yzk::media::Bytes &previous,
        const yzk::media::Bytes &next, uint32_t flags) const override {
        const media::CodecLaneScope primary;
        const media::AdaptiveBridgeFrame tiles(source_.width(), source_.height(), enabled_, budget_headroom_);
        return source_.decode_with_tiles(index, previous, next, flags, tiles.executor());
    }
};
