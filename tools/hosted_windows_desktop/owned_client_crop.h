#pragma once

#include <cstdint>
#include <optional>

namespace urgal_wgc {
struct Box { std::int32_t left, top, right, bottom; }; // Right/bottom exclusive.
struct Point { std::int32_t x, y; };
constexpr std::int32_t client_width = 640, client_height = 480;

// The captioned-window binding has already verified HWND, process, DPI,
// exact 640x480 client size and stable DWM physical geometry. This does not
// acquire a window: it only translates client pixels into that bound frame.
constexpr std::optional<Box> frame_crop(Box visible, Point origin, Box crop) noexcept
{
    using I = std::int64_t;
    const I width = I(visible.right) - visible.left, height = I(visible.bottom) - visible.top;
    const I x = I(origin.x) - visible.left, y = I(origin.y) - visible.top;
    if (x < 0 || y < 0 || x + client_width > width || y + client_height > height ||
        width > client_width + 256 || height > client_height + 256 ||
        crop.left < 0 || crop.top < 0 || crop.left >= crop.right || crop.top >= crop.bottom ||
        crop.right > client_width || crop.bottom > client_height)
        return std::nullopt;
    return Box{std::int32_t(x + crop.left), std::int32_t(y + crop.top),
        std::int32_t(x + crop.right), std::int32_t(y + crop.bottom)};
}

// Fixed SR01 A04 shapes, not a general capture profile. The score contains
// the existing three 12x20 digit tiles. The staff covers LOCAL_X origins
// 190..281, 27x66 artwork and 345 + [0,16] vertical origins. These bounds
// are deliberately insufficient to establish the old full-frame context.
constexpr Box first_l_score{97, 360, 135, 380};
constexpr Box first_l_staff{190, 345, 308, 427};
}
