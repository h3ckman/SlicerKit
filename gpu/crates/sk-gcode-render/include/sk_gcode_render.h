/* SPDX-License-Identifier: MPL-2.0 */
/*
 * sk_gcode_render.h: SlicerKit's G-code preview renderer on wgpu (forge D-53), for Swift on
 * Apple platforms and Kotlin (through JNI) on Android. The web uses its wasm-bindgen API.
 *
 * Objects:
 *   SKGRContext  the GPU, its queue and the pipelines. One per process; thread-safe.
 *   SKGRScene    one document's moves on the GPU, 28 bytes a move, uploaded once.
 *                Immutable and thread-safe once made.
 *   SKGRTarget   where frames go: a CAMetalLayer, an ANativeWindow, or an offscreen
 *                texture. Use each target from one thread at a time.
 *
 * Every call that can fail returns SKGR_OK or an SKGR_ERR_* code, with a message from
 * skgr_last_error() on the same thread. Destroy scenes and targets before their context.
 * Matrices are column-major; positions are millimetres with Z up.
 */
#ifndef SK_GCODE_RENDER_H
#define SK_GCODE_RENDER_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define SKGR_ABI_VERSION 1u

#define SKGR_OK 0
#define SKGR_ERR_UNAVAILABLE 1      /* no GPU, or one without storage buffers in vertex shaders */
#define SKGR_ERR_INVALID_ARGUMENT 2
#define SKGR_ERR_OUT_OF_MEMORY 3    /* the scene is larger than the device allows or has room for */
#define SKGR_ERR_SURFACE_LOST 4
#define SKGR_ERR_GPU 5
#define SKGR_ERR_INTERNAL 6

/* SKGRFrame.coloring (GCodeKitUI's GCodePreview.Coloring, in order). */
#define SKGR_COLORING_FEATURE 0u
#define SKGR_COLORING_SPEED 1u
#define SKGR_COLORING_FAN 2u
#define SKGR_COLORING_HEIGHT 3u
#define SKGR_COLORING_WIDTH 4u
#define SKGR_COLORING_FLOW 5u
#define SKGR_COLORING_TOOL 6u

typedef struct SKGRContext SKGRContext;
typedef struct SKGRScene SKGRScene;
typedef struct SKGRTarget SKGRTarget;

/* One move: 16 bytes beside its 12-byte end point. GCodeKitUI's GPUSegment. */
typedef struct SKGRSegment {
    float width;   /* mm */
    float height;  /* mm */
    float speed;   /* mm/s */
    uint32_t info; /* kind (bits 0-7: 0 travel, 1 extrusion), feature-table index (8-15),
                      tool (16-23), fan 0-255 (24-31) */
} SKGRSegment;

/* Colours in linear sRGB (RGBA), laid out as the shader's uniform block: 4752 bytes. */
typedef struct SKGRPalette {
    float features[256][4];   /* by feature-table index */
    float gradient[5][4];     /* stops for the numeric colourings */
    float tools[16][4];
    float travel[4];
    float marker[4];
    float bed[4];             /* already blended over the background */
    float background[4];
    uint8_t visible[256];     /* nonzero: the line type at that index shows */
} SKGRPalette;

/* One frame: 176 bytes. */
typedef struct SKGRFrame {
    float view[16];           /* world to camera; rigid */
    float projection[16];     /* camera to clip, depth 0...1 */
    float marker[4];          /* tool marker tip xyz and height (w) in mm; w <= 0 hides it */
    uint32_t first_move;      /* moves first_move ..< first_move + move_count are drawn */
    uint32_t move_count;
    uint32_t coloring;        /* SKGR_COLORING_* */
    uint32_t tool_count;      /* 1...16 */
    float range_min;          /* value range of the numeric colouring's gradient */
    float range_max;
    uint32_t show_travel;     /* nonzero: travel moves as lines */
    uint32_t reserved;
} SKGRFrame;

uint32_t skgr_abi_version(void);
const char *skgr_last_error(void);

/* Slow (tens of milliseconds): call once, off the main thread. */
int32_t skgr_context_create(SKGRContext **out);
void skgr_context_destroy(SKGRContext *context);
/* "Apple M3 Max (Metal)": writes at most capacity bytes with the NUL; returns the full length. */
size_t skgr_context_describe(const SKGRContext *context, char *buffer, size_t capacity);
uint64_t skgr_context_max_moves(const SKGRContext *context);
int32_t skgr_context_wait_idle(const SKGRContext *context);

/* Reads the caller's buffers in place and copies them once, into GPU memory:
   points: move_count + 1 packed points (x, y, z floats); move m runs from point m to m + 1.
   grid: grid_vertex_count packed points forming a line list, or NULL. */
int32_t skgr_scene_create(const SKGRContext *context, const float *points, const SKGRSegment *segments,
                          size_t move_count, const float *grid, size_t grid_vertex_count, SKGRScene **out);
uint64_t skgr_scene_gpu_bytes(const SKGRScene *scene);
void skgr_scene_destroy(SKGRScene *scene);

#if defined(__APPLE__)
/* layer: a CAMetalLayer that outlives the target. Sizes in pixels. */
int32_t skgr_target_create_metal_layer(const SKGRContext *context, void *layer, uint32_t width, uint32_t height,
                                       SKGRTarget **out);
#endif
#if defined(__ANDROID__)
/* window: an ANativeWindow (ANativeWindow_fromSurface) the caller holds for the target's life. */
int32_t skgr_target_create_android_window(const SKGRContext *context, void *window, uint32_t width,
                                          uint32_t height, SKGRTarget **out);
#endif
int32_t skgr_target_create_offscreen(const SKGRContext *context, uint32_t width, uint32_t height, SKGRTarget **out);
int32_t skgr_target_resize(const SKGRContext *context, SKGRTarget *target, uint32_t width, uint32_t height);
uint32_t skgr_target_sample_count(const SKGRTarget *target);
/* Draws and presents one frame; scene may be NULL (clears to the background). */
int32_t skgr_target_draw(const SKGRContext *context, SKGRTarget *target, const SKGRScene *scene,
                         const SKGRFrame *frame, const SKGRPalette *palette);
/* Offscreen targets: RGBA8 sRGB, rows top to bottom, width * height * 4 bytes. */
int32_t skgr_target_read_pixels(const SKGRContext *context, const SKGRTarget *target, uint8_t *pixels,
                                size_t capacity);
void skgr_target_destroy(SKGRTarget *target);

void skgr_palette_init(SKGRPalette *palette);
void skgr_frame_init(SKGRFrame *frame);

#ifdef __cplusplus
}
#endif

#endif /* SK_GCODE_RENDER_H */
