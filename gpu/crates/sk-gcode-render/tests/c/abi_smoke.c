// SPDX-License-Identifier: MPL-2.0
// Compiles against sk_gcode_render.h and links the library: checks the header's layouts
// against the library's, and draws one offscreen frame when there is a GPU.
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "sk_gcode_render.h"

#define CHECK(condition)                                                     \
    do {                                                                     \
        if (!(condition)) {                                                  \
            fprintf(stderr, "failed: %s (line %d)\n", #condition, __LINE__); \
            return 1;                                                        \
        }                                                                    \
    } while (0)

_Static_assert(sizeof(SKGRSegment) == 16, "28 bytes a move: 12 for the point, 16 here");
_Static_assert(sizeof(SKGRPalette) == 4752, "the shader's Palette block");
_Static_assert(offsetof(SKGRPalette, gradient) == 4096, "gradient");
_Static_assert(offsetof(SKGRPalette, tools) == 4176, "tools");
_Static_assert(offsetof(SKGRPalette, travel) == 4432, "travel");
_Static_assert(offsetof(SKGRPalette, visible) == 4496, "visible");
_Static_assert(sizeof(SKGRFrame) == 176, "frame");
_Static_assert(offsetof(SKGRFrame, first_move) == 144, "first_move");

int main(void) {
    CHECK(skgr_abi_version() == SKGR_ABI_VERSION);

    SKGRPalette palette;
    SKGRFrame frame;
    skgr_palette_init(&palette);
    skgr_frame_init(&frame);
    CHECK(palette.visible[255] == 1);
    CHECK(frame.view[0] == 1.0f && frame.view[5] == 1.0f && frame.move_count == 0);

    SKGRContext *context = NULL;
    if (skgr_context_create(&context) != SKGR_OK) {
        printf("abi smoke: layouts passed; no GPU here (%s)\n", skgr_last_error());
        return 0;
    }
    char name[128];
    size_t length = skgr_context_describe(context, name, sizeof name);
    CHECK(length > 0 && strlen(name) == (length < sizeof name ? length : sizeof name - 1));
    printf("GPU: %s; at most %llu moves a scene\n", name, (unsigned long long)skgr_context_max_moves(context));

    // One 20 mm extrusion along X at z = 0.2, seen from above.
    float points[] = {0, 0, 0.2f, 20, 0, 0.2f};
    SKGRSegment segment = {0.45f, 0.2f, 30, 1u | (1u << 8)};
    SKGRScene *scene = NULL;
    CHECK(skgr_scene_create(context, points, &segment, 1, NULL, 0, &scene) == SKGR_OK);
    CHECK(skgr_scene_gpu_bytes(scene) >= 28);
    CHECK(skgr_scene_create(context, NULL, &segment, 1, NULL, 0, &scene) == SKGR_ERR_INVALID_ARGUMENT);
    CHECK(strstr(skgr_last_error(), "null") != NULL);

    SKGRTarget *target = NULL;
    CHECK(skgr_target_create_offscreen(context, 32, 32, &target) == SKGR_OK);
    // Orthographic-ish: the camera's view is the identity, the projection scales the 20 mm
    // line to the middle of the frame and maps z 0.2 into depth 0...1.
    memset(frame.projection, 0, sizeof frame.projection);
    frame.projection[0] = 0.08f;
    frame.projection[5] = 2.0f;
    frame.projection[10] = 0.01f;
    frame.projection[12] = -0.8f;
    frame.projection[14] = 0.5f;
    frame.projection[15] = 1;
    frame.move_count = 1;
    for (int i = 0; i < 4; i++) {
        palette.features[1][i] = i == 0 || i == 3 ? 1.0f : 0.0f;
        palette.background[i] = i == 2 || i == 3 ? 1.0f : 0.0f;
    }
    CHECK(skgr_target_draw(context, target, scene, &frame, &palette) == SKGR_OK);
    unsigned char pixels[32 * 32 * 4];
    CHECK(skgr_target_read_pixels(context, target, pixels, sizeof pixels) == SKGR_OK);
    int red = 0;
    for (int i = 0; i < 32 * 32; i++) {
        if (pixels[i * 4] > pixels[i * 4 + 2] + 60) red++; /* red dominates (the highlight adds white) */
    }
    CHECK(red > 0);
    frame.move_count = 2;
    CHECK(skgr_target_draw(context, target, scene, &frame, &palette) == SKGR_ERR_INVALID_ARGUMENT);

    skgr_target_destroy(target);
    skgr_scene_destroy(scene);
    skgr_context_destroy(context);
    printf("abi smoke: passed (%d line pixels)\n", red);
    return 0;
}
