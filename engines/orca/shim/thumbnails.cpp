// SPDX-License-Identifier: AGPL-3.0-only
/*
 * thumbnails.cpp: preview images for the G-code header, drawn without a GPU.
 *
 * The desktop app renders thumbnails with OpenGL; the engine has no GL context on a phone,
 * so it draws the plate's printable parts itself: a three-quarter view from the front,
 * flat-shaded in the filament's color on a transparent background, depth-tested, and
 * supersampled 2x2 for smooth edges. Libslic3r compresses the pixels (PNG, JPG, or QOI)
 * and writes the blocks, as it does on the desktop.
 *
 * Written for SlicerKit. Part of SlicerKitOrca (AGPL-3.0-only).
 */
#include "shim.hpp"

#include <libslic3r/Model.hpp>
#include <libslic3r/GCode/ThumbnailData.hpp>

#include <algorithm>
#include <array>
#include <cmath>
#include <limits>

using namespace Slic3r;

namespace sk_orca {

namespace {

constexpr int supersample = 2;

struct Color { double r, g, b; };

// "#RRGGBB" → 0…1; OrcaSlicer's green when the filament has no usable color.
Color parse_color(const std::string &hex) {
    if (hex.size() == 7 && hex[0] == '#') {
        try {
            const unsigned long value = std::stoul(hex.substr(1), nullptr, 16);
            return {double((value >> 16) & 0xff) / 255, double((value >> 8) & 0xff) / 255, double(value & 0xff) / 255};
        } catch (const std::exception &) {}
    }
    return {0.0, 0.68, 0.26};
}

// Calls `visit` with each printable triangle's corners in plate coordinates. The meshes
// are walked again for every pass instead of copied, so a large plate costs no extra memory.
template <typename Visit>
void for_each_triangle(const Model &model, Visit visit) {
    for (const ModelObject *object : model.objects)
        for (const ModelInstance *instance : object->instances) {
            if (!instance->printable) continue;
            const Transform3d instance_matrix = instance->get_matrix();
            for (const ModelVolume *volume : object->volumes) {
                if (!volume->is_model_part()) continue;
                const Transform3d matrix = instance_matrix * volume->get_matrix();
                const indexed_triangle_set &its = volume->mesh().its;
                for (const Vec3i32 &face : its.indices) {
                    const std::array<Vec3d, 3> corners = {matrix * its.vertices[face[0]].cast<double>(),
                                                          matrix * its.vertices[face[1]].cast<double>(),
                                                          matrix * its.vertices[face[2]].cast<double>()};
                    visit(corners);
                }
            }
        }
}

ThumbnailData draw(const Model &model, unsigned int width, unsigned int height, Color color) {
    ThumbnailData image;
    image.set(width, height);
    std::fill(image.pixels.begin(), image.pixels.end(), 0);  // transparent
    if (width == 0 || height == 0) return image;

    // The camera looks at the plate from the front, a little to the left and above.
    const Vec3d to_eye = Vec3d(-0.45, -1.0, 0.75).normalized();
    const Vec3d forward = -to_eye;
    const Vec3d right = forward.cross(Vec3d::UnitZ()).normalized();
    const Vec3d up = right.cross(forward);
    const Vec3d light = (to_eye + Vec3d(0.3, 0.0, 0.5)).normalized();

    // Fit the parts' projection into the image with a small margin, keeping proportions.
    double min_x = std::numeric_limits<double>::max(), max_x = -min_x, min_y = min_x, max_y = -min_x;
    bool any = false;
    for_each_triangle(model, [&](const std::array<Vec3d, 3> &corners) {
        any = true;
        for (const Vec3d &p : corners) {
            min_x = std::min(min_x, p.dot(right)); max_x = std::max(max_x, p.dot(right));
            min_y = std::min(min_y, p.dot(up));    max_y = std::max(max_y, p.dot(up));
        }
    });
    if (!any) return image;
    const int w = int(width) * supersample, h = int(height) * supersample;
    const double margin = 0.06;
    const double extent_x = std::max(max_x - min_x, 1e-6), extent_y = std::max(max_y - min_y, 1e-6);
    const double scale = std::min(w * (1 - 2 * margin) / extent_x, h * (1 - 2 * margin) / extent_y);
    const double offset_x = (w - extent_x * scale) / 2, offset_y = (h - extent_y * scale) / 2;

    // Rows run bottom to top, as libslic3r's compressors expect (OpenGL's order).
    std::vector<float> depth(size_t(w) * size_t(h), std::numeric_limits<float>::max());
    std::vector<std::array<float, 3>> shade(size_t(w) * size_t(h));
    std::vector<bool> covered(size_t(w) * size_t(h), false);

    for_each_triangle(model, [&](const std::array<Vec3d, 3> &world) {
        Vec3d normal = (world[1] - world[0]).cross(world[2] - world[0]);
        const double length = normal.norm();
        if (length < 1e-12) return;
        normal /= length;
        if (normal.dot(to_eye) < 0) normal = -normal;  // draw both sides of open meshes
        const double brightness = 0.35 + 0.65 * std::max(0.0, normal.dot(light));
        const std::array<float, 3> rgb = {float(color.r * brightness), float(color.g * brightness), float(color.b * brightness)};

        std::array<Vec3d, 3> s;  // screen x, y, and depth
        for (int k = 0; k < 3; ++k) {
            const Vec3d &p = world[k];
            s[k] = Vec3d((p.dot(right) - min_x) * scale + offset_x, (p.dot(up) - min_y) * scale + offset_y, p.dot(forward));
        }
        const double area = (s[1].x() - s[0].x()) * (s[2].y() - s[0].y()) - (s[2].x() - s[0].x()) * (s[1].y() - s[0].y());
        if (std::abs(area) < 1e-12) return;
        const int x0 = std::max(0, int(std::floor(std::min({s[0].x(), s[1].x(), s[2].x()}))));
        const int x1 = std::min(w - 1, int(std::ceil(std::max({s[0].x(), s[1].x(), s[2].x()}))));
        const int y0 = std::max(0, int(std::floor(std::min({s[0].y(), s[1].y(), s[2].y()}))));
        const int y1 = std::min(h - 1, int(std::ceil(std::max({s[0].y(), s[1].y(), s[2].y()}))));
        for (int y = y0; y <= y1; ++y)
            for (int x = x0; x <= x1; ++x) {
                const double px = x + 0.5, py = y + 0.5;
                // Barycentric weights; a pixel center on an edge belongs to the triangle.
                const double b0 = ((s[1].x() - px) * (s[2].y() - py) - (s[2].x() - px) * (s[1].y() - py)) / area;
                const double b1 = ((s[2].x() - px) * (s[0].y() - py) - (s[0].x() - px) * (s[2].y() - py)) / area;
                const double b2 = 1 - b0 - b1;
                if (b0 < 0 || b1 < 0 || b2 < 0) continue;
                const float z = float(b0 * s[0].z() + b1 * s[1].z() + b2 * s[2].z());
                const size_t index = size_t(y) * size_t(w) + size_t(x);
                if (z >= depth[index]) continue;
                depth[index] = z;
                shade[index] = rgb;
                covered[index] = true;
            }
    });

    // Average each 2x2 block; coverage becomes alpha, so edges blend with any background.
    for (unsigned int y = 0; y < height; ++y)
        for (unsigned int x = 0; x < width; ++x) {
            float r = 0, g = 0, b = 0;
            int count = 0;
            for (int dy = 0; dy < supersample; ++dy)
                for (int dx = 0; dx < supersample; ++dx) {
                    const size_t index = size_t(int(y) * supersample + dy) * size_t(w) + size_t(int(x) * supersample + dx);
                    if (!covered[index]) continue;
                    r += shade[index][0]; g += shade[index][1]; b += shade[index][2];
                    ++count;
                }
            if (count == 0) continue;
            unsigned char *pixel = &image.pixels[(size_t(y) * width + x) * 4];
            pixel[0] = (unsigned char) std::lround(std::clamp(r / count, 0.f, 1.f) * 255);
            pixel[1] = (unsigned char) std::lround(std::clamp(g / count, 0.f, 1.f) * 255);
            pixel[2] = (unsigned char) std::lround(std::clamp(b / count, 0.f, 1.f) * 255);
            pixel[3] = (unsigned char) std::lround(255.0 * count / (supersample * supersample));
        }
    return image;
}

} // namespace

std::vector<ThumbnailData> render_thumbnails(const Model &model, const std::string &filament_color, const ThumbnailsParams &params) {
    const Color color = parse_color(filament_color);
    ThumbnailsList images;
    for (const Vec2d &size : params.sizes)
        images.push_back(draw(model, (unsigned int) size.x(), (unsigned int) size.y(), color));
    return images;
}

} // namespace sk_orca
