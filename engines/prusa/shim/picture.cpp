// SPDX-License-Identifier: AGPL-3.0-only
/*
 * picture.cpp: see picture.hpp. Each triangle has one shade, the nearest one wins at each pixel,
 * and every pixel is the average of four, for smooth edges.
 *
 * Written for SlicerKit. Part of SlicerKitPrusa (AGPL-3.0-only).
 */
#include "picture.hpp"

#include <algorithm>
#include <charconv>
#include <cmath>
#include <limits>

namespace sk_prusa {

namespace {

double dot(const Corner &a, const Corner &b) {
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
}
Corner cross(const Corner &a, const Corner &b) {
    return {a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]};
}
Corner minus(const Corner &a, const Corner &b) {
    return {a[0] - b[0], a[1] - b[1], a[2] - b[2]};
}
Corner unit(const Corner &a) {
    const double length = std::sqrt(dot(a, a));
    return {a[0] / length, a[1] / length, a[2] / length};
}

} // namespace

Color color_from(const std::string &hex) {
    unsigned value = 0;
    if (hex.size() == 7 && hex[0] == '#') {
        const auto end = hex.data() + hex.size();
        if (const auto result = std::from_chars(hex.data() + 1, end, value, 16); result.ec == std::errc() && result.ptr == end)
            return {((value >> 16) & 0xff) / 255.0, ((value >> 8) & 0xff) / 255.0, (value & 0xff) / 255.0};
    }
    return {1.0, 0.5, 0.0};
}

std::vector<uint8_t> draw_picture(const Triangles &triangles, int width, int height, Color color) {
    std::vector<uint8_t> pixels(size_t(width) * size_t(height) * 4, 0);

    const Corner to_eye = unit({-0.45, -1.0, 0.75});
    const Corner forward = {-to_eye[0], -to_eye[1], -to_eye[2]};
    const Corner right = unit(cross(forward, {0, 0, 1}));
    const Corner up = cross(right, forward);
    const Corner light = unit({to_eye[0] + 0.3, to_eye[1], to_eye[2] + 0.5});

    // Fit what's seen into the picture with a small margin, in proportion.
    double left = std::numeric_limits<double>::max(), low = left, far_right = -left, high = -left;
    triangles([&](const Triangle &triangle) {
        for (const Corner &corner : triangle) {
            left = std::min(left, dot(corner, right));
            far_right = std::max(far_right, dot(corner, right));
            low = std::min(low, dot(corner, up));
            high = std::max(high, dot(corner, up));
        }
    });
    if (left > far_right) return pixels;
    constexpr int samples = 2;              // on each side of a pixel
    constexpr double margin = 0.06;
    const int w = width * samples, h = height * samples;
    const double span_x = std::max(far_right - left, 1e-6), span_y = std::max(high - low, 1e-6);
    const double scale = std::min(w * (1 - 2 * margin) / span_x, h * (1 - 2 * margin) / span_y);
    const double shift_x = (w - span_x * scale) / 2, shift_y = (h - span_y * scale) / 2;

    // How bright the nearest triangle is at each sample, and how far away; below 0 is nothing.
    std::vector<float> depth(size_t(w) * size_t(h), std::numeric_limits<float>::max());
    std::vector<float> brightness(depth.size(), -1);
    triangles([&](const Triangle &triangle) {
        const Corner across = cross(minus(triangle[1], triangle[0]), minus(triangle[2], triangle[0]));
        if (dot(across, across) < 1e-24) return;
        const Corner normal = unit(across);
        const double side = dot(normal, to_eye) < 0 ? -1 : 1;   // an open mesh shows its inside too
        const float shade = float(0.35 + 0.65 * std::max(0.0, side * dot(normal, light)));

        std::array<Corner, 3> s;            // the corners in the picture, with their distance
        for (int k = 0; k < 3; ++k)
            s[k] = {(dot(triangle[k], right) - left) * scale + shift_x, (high - dot(triangle[k], up)) * scale + shift_y,
                    dot(triangle[k], forward)};
        const double area = (s[1][0] - s[0][0]) * (s[2][1] - s[0][1]) - (s[2][0] - s[0][0]) * (s[1][1] - s[0][1]);
        if (std::abs(area) < 1e-12) return;
        const auto [x_low, x_high] = std::minmax({s[0][0], s[1][0], s[2][0]});
        const auto [y_low, y_high] = std::minmax({s[0][1], s[1][1], s[2][1]});
        const int x0 = std::max(0, int(std::floor(x_low))), x1 = std::min(w - 1, int(std::ceil(x_high)));
        const int y0 = std::max(0, int(std::floor(y_low))), y1 = std::min(h - 1, int(std::ceil(y_high)));
        for (int y = y0; y <= y1; ++y) {
            for (int x = x0; x <= x1; ++x) {
                const double px = x + 0.5, py = y + 0.5;
                // How much of each corner is in this sample. On an edge it's still inside.
                const double a = ((s[1][0] - px) * (s[2][1] - py) - (s[2][0] - px) * (s[1][1] - py)) / area;
                const double b = ((s[2][0] - px) * (s[0][1] - py) - (s[0][0] - px) * (s[2][1] - py)) / area;
                const double c = 1 - a - b;
                if (a < 0 || b < 0 || c < 0) continue;
                const float distance = float(a * s[0][2] + b * s[1][2] + c * s[2][2]);
                const size_t index = size_t(y) * size_t(w) + size_t(x);
                if (distance >= depth[index]) continue;
                depth[index] = distance;
                brightness[index] = shade;
            }
        }
    });

    for (int y = 0; y < height; ++y) {
        for (int x = 0; x < width; ++x) {
            double sum = 0;
            int count = 0;
            for (int sample = 0; sample < samples * samples; ++sample) {
                const size_t row = size_t(y) * samples + size_t(sample / samples);
                const float shade = brightness[row * size_t(w) + size_t(x) * samples + size_t(sample % samples)];
                if (shade < 0) continue;
                sum += shade;
                ++count;
            }
            if (count == 0) continue;
            uint8_t *pixel = &pixels[(size_t(y) * size_t(width) + size_t(x)) * 4];
            const double each[] = {color.red, color.green, color.blue};
            for (int channel = 0; channel < 3; ++channel)
                pixel[channel] = uint8_t(std::lround(std::clamp(each[channel] * sum / count, 0.0, 1.0) * 255));
            pixel[3] = uint8_t(std::lround(255.0 * count / (samples * samples)));
        }
    }
    return pixels;
}

} // namespace sk_prusa
