// SPDX-License-Identifier: AGPL-3.0-only
/*
 * picture.hpp: a picture of what's on the plate, for the G-code header, drawn without a GPU.
 *
 * It knows no slicer's types, so that another engine's shim can use it as it is.
 *
 * Written for SlicerKit. Part of SlicerKitPrusa (AGPL-3.0-only).
 */
#ifndef SK_PRUSA_PICTURE_HPP
#define SK_PRUSA_PICTURE_HPP

#include <array>
#include <cstdint>
#include <functional>
#include <string>
#include <vector>

namespace sk_prusa {

using Corner = std::array<double, 3>;       // x, y and z on the plate, in millimeters
using Triangle = std::array<Corner, 3>;

// Calls what it's given with each triangle. Drawing walks them twice, so that a large plate isn't
// copied.
using Triangles = std::function<void(const std::function<void(const Triangle &)> &)>;

struct Color {
    double red, green, blue;                // 0 to 1
};

// "#RRGGBB" as a color. Anything else, such as a filament without a color, is PrusaSlicer's orange.
Color color_from(const std::string &hex);

// The parts in this color on a transparent background, seen from the front, a little from the left
// and from above: red, green, blue and alpha for each pixel, the top row first.
std::vector<uint8_t> draw_picture(const Triangles &triangles, int width, int height, Color color);

} // namespace sk_prusa

#endif // SK_PRUSA_PICTURE_HPP
