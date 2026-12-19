#include "owned_client_crop.h"

#include <limits>

using urgal_wgc::Box;
using urgal_wgc::Point;
using urgal_wgc::frame_crop;
using urgal_wgc::first_l_score;
using urgal_wgc::first_l_staff;

// Deliberately include negative desktop screen positions and a real caption inset.
constexpr Box frame{-62, -82, 600, 438};
constexpr Point client{-55, -51};

constexpr bool maps(Box bounds, Point origin, Box crop, Box expected)
{
    const auto b = frame_crop(bounds, origin, crop);
    return b && b->left == expected.left && b->top == expected.top &&
        b->right == expected.right && b->bottom == expected.bottom;
}

static_assert(maps(frame, client, first_l_score, {104, 391, 142, 411}));
static_assert(maps(frame, client, first_l_staff, {197, 376, 315, 458}));
static_assert(maps(frame, client, {63, 63, 67, 66}, {70, 94, 74, 97})); // existing +1 control column
static_assert(maps({0, 0, 640, 480}, {0, 0}, {575, 415, 578, 418}, {575, 415, 578, 418}));
static_assert(!maps(frame, client, first_l_score, {105, 391, 143, 411}));
static_assert(!frame_crop(frame, {-63, -51}, first_l_score));
static_assert(!frame_crop(frame, {-55, -41}, first_l_score)); // client bottom outside the frame
static_assert(!frame_crop({-300, -300, 600, 438}, client, first_l_staff));
static_assert(!frame_crop(frame, client, {0, 0, 1, 0}));
static_assert(!frame_crop(frame, client, {639, 479, 641, 480}));
static_assert(!frame_crop(frame, client, {-1, 0, 1, 1}));
static_assert(!frame_crop(frame, {std::numeric_limits<std::int32_t>::max(), -51}, first_l_staff));
static_assert(maps(frame, client, {639, 479, 640, 480}, {646, 510, 647, 511}));

int main() {}
