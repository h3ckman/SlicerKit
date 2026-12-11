// SPDX-License-Identifier: MPL-2.0
//! The C ABI (`include/sk_gcode_render.h`) for Swift on Apple platforms and Kotlin (JNI) on
//! Android. Handles are opaque pointers; every call catches panics and reports failures
//! through a status code and `skgr_last_error`.

use std::cell::RefCell;
#[cfg(any(target_vendor = "apple", target_os = "android"))]
use std::ffi::c_void;
use std::ffi::{CString, c_char};
use std::panic::{AssertUnwindSafe, catch_unwind};

use crate::{Context, Error, FrameInput, Palette, Scene, Segment, Target};

pub const SKGR_OK: i32 = 0;
pub const SKGR_ERR_UNAVAILABLE: i32 = 1;
pub const SKGR_ERR_INVALID_ARGUMENT: i32 = 2;
pub const SKGR_ERR_OUT_OF_MEMORY: i32 = 3;
pub const SKGR_ERR_SURFACE_LOST: i32 = 4;
pub const SKGR_ERR_GPU: i32 = 5;
pub const SKGR_ERR_INTERNAL: i32 = 6;

/// Bumped when the header changes incompatibly.
pub const SKGR_ABI_VERSION: u32 = 1;

thread_local! {
    static LAST_ERROR: RefCell<CString> = RefCell::new(CString::default());
}

fn record(code: i32, message: String) -> i32 {
    let text = CString::new(message.replace('\0', " ")).unwrap_or_default();
    LAST_ERROR.with(|last| *last.borrow_mut() = text);
    code
}

fn code_of(error: Error) -> i32 {
    let code = match &error {
        Error::Unavailable(_) => SKGR_ERR_UNAVAILABLE,
        Error::InvalidArgument(_) => SKGR_ERR_INVALID_ARGUMENT,
        Error::OutOfMemory(_) => SKGR_ERR_OUT_OF_MEMORY,
        Error::SurfaceLost(_) => SKGR_ERR_SURFACE_LOST,
        Error::Gpu(_) => SKGR_ERR_GPU,
    };
    record(code, error.to_string())
}

/// Runs `body`, turning errors and panics into a status code.
fn guarded(body: impl FnOnce() -> Result<(), Error>) -> i32 {
    match catch_unwind(AssertUnwindSafe(body)) {
        Ok(Ok(())) => SKGR_OK,
        Ok(Err(error)) => code_of(error),
        Err(panic) => {
            let message = panic
                .downcast_ref::<&str>()
                .map(|s| s.to_string())
                .or_else(|| panic.downcast_ref::<String>().cloned())
                .unwrap_or_else(|| "panic".into());
            record(SKGR_ERR_INTERNAL, format!("internal error: {message}"))
        }
    }
}

/// # Safety
/// `pointer` is null or points to a live `T`.
unsafe fn require<'a, T>(pointer: *const T, what: &str) -> Result<&'a T, Error> {
    // SAFETY: the caller passes a handle this library made, or null.
    unsafe { pointer.as_ref() }.ok_or_else(|| Error::InvalidArgument(format!("{what} is null")))
}

/// # Safety
/// As `require`, and nothing else uses the value meanwhile.
unsafe fn require_mut<'a, T>(pointer: *mut T, what: &str) -> Result<&'a mut T, Error> {
    // SAFETY: as in `require`; the header says a target is used from one thread at a time.
    unsafe { pointer.as_mut() }.ok_or_else(|| Error::InvalidArgument(format!("{what} is null")))
}

fn write_out<T>(out: *mut *mut T, value: T) -> Result<(), Error> {
    if out.is_null() {
        return Err(Error::InvalidArgument("the out pointer is null".into()));
    }
    // SAFETY: checked non-null; the caller owns the slot.
    unsafe { *out = Box::into_raw(Box::new(value)) };
    Ok(())
}

/// The ABI version this library implements (`SKGR_ABI_VERSION`).
#[unsafe(no_mangle)]
pub extern "C" fn skgr_abi_version() -> u32 {
    SKGR_ABI_VERSION
}

/// The message of the last failed call on this thread; valid until the next call on it.
#[unsafe(no_mangle)]
pub extern "C" fn skgr_last_error() -> *const c_char {
    LAST_ERROR.with(|last| last.borrow().as_ptr())
}

/// Finds a GPU and sets it up. Slow (tens of milliseconds): call it once, off the main thread.
#[unsafe(no_mangle)]
pub extern "C" fn skgr_context_create(out: *mut *mut Context) -> i32 {
    guarded(|| write_out(out, Context::new_blocking()?))
}

/// # Safety
/// `context` is null or from `skgr_context_create`, with no scene or target left.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn skgr_context_destroy(context: *mut Context) {
    if !context.is_null() {
        // SAFETY: made by Box::into_raw in skgr_context_create.
        drop(unsafe { Box::from_raw(context) });
    }
}

/// Writes the GPU's name and API, such as "Apple M3 Max (Metal)", NUL-terminated and
/// truncated to fit `capacity`. Returns the full length without the NUL.
///
/// # Safety
/// `buffer` holds `capacity` bytes, or `capacity` is 0.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn skgr_context_describe(context: *const Context, buffer: *mut c_char, capacity: usize) -> usize {
    let Ok(context) = (unsafe { require(context, "context") }) else { return 0 };
    let text = context.adapter_description();
    if capacity > 0 && !buffer.is_null() {
        let count = text.len().min(capacity - 1);
        // SAFETY: the caller promises `capacity` bytes.
        unsafe {
            std::ptr::copy_nonoverlapping(text.as_ptr().cast::<c_char>(), buffer, count);
            *buffer.add(count) = 0;
        }
    }
    text.len()
}

/// The most moves one scene can hold on this device.
///
/// # Safety
/// Handles are null or live ones from this library.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn skgr_context_max_moves(context: *const Context) -> u64 {
    unsafe { require(context, "context") }.map_or(0, Context::max_moves)
}

/// Waits until the GPU has finished all submitted work (tests and benchmarks).
///
/// # Safety
/// Handles are null or live ones from this library.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn skgr_context_wait_idle(context: *const Context) -> i32 {
    guarded(|| unsafe { require(context, "context") }?.wait_idle())
}

/// Uploads a document's moves, reading them in place: `points` is `move_count + 1` packed
/// points (three floats each), `segments` is `move_count` records; `grid` is
/// `grid_vertex_count` packed points (a line list) or null. Safe to call off the main thread.
///
/// # Safety
/// The pointers hold the counts given.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn skgr_scene_create(
    context: *const Context,
    points: *const f32,
    segments: *const Segment,
    move_count: usize,
    grid: *const f32,
    grid_vertex_count: usize,
    out: *mut *mut Scene,
) -> i32 {
    guarded(|| {
        let context = unsafe { require(context, "context") }?;
        if points.is_null() || segments.is_null() {
            return Err(Error::InvalidArgument("points or segments is null".into()));
        }
        // SAFETY: the caller promises the counts; nothing is copied until the GPU upload.
        let points = unsafe { std::slice::from_raw_parts(points, (move_count + 1) * 3) };
        let segments = unsafe { std::slice::from_raw_parts(segments, move_count) };
        let grid = if grid.is_null() || grid_vertex_count == 0 {
            &[][..]
        } else {
            // SAFETY: as above.
            unsafe { std::slice::from_raw_parts(grid, grid_vertex_count * 3) }
        };
        write_out(out, Scene::new(context, points, segments, grid)?)
    })
}

/// Bytes on the GPU for a scene.
///
/// # Safety
/// Handles are null or live ones from this library.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn skgr_scene_gpu_bytes(scene: *const Scene) -> u64 {
    unsafe { require(scene, "scene") }.map_or(0, Scene::gpu_bytes)
}

/// # Safety
/// `scene` is null or from `skgr_scene_create`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn skgr_scene_destroy(scene: *mut Scene) {
    if !scene.is_null() {
        // SAFETY: made by Box::into_raw in skgr_scene_create.
        drop(unsafe { Box::from_raw(scene) });
    }
}

/// A target drawing into a `CAMetalLayer` (Apple platforms), sized in pixels.
///
/// # Safety
/// `layer` is a `CAMetalLayer` that outlives the target.
#[cfg(target_vendor = "apple")]
#[unsafe(no_mangle)]
pub unsafe extern "C" fn skgr_target_create_metal_layer(
    context: *const Context,
    layer: *mut c_void,
    width: u32,
    height: u32,
    out: *mut *mut Target,
) -> i32 {
    guarded(|| {
        let context = unsafe { require(context, "context") }?;
        // SAFETY: the caller promises a CAMetalLayer.
        write_out(out, unsafe { Target::from_metal_layer(context, layer, width, height) }?)
    })
}

/// A target drawing into an `ANativeWindow` (Android), sized in pixels.
///
/// # Safety
/// `window` is an `ANativeWindow` the caller holds a reference to for the target's life.
#[cfg(target_os = "android")]
#[unsafe(no_mangle)]
pub unsafe extern "C" fn skgr_target_create_android_window(
    context: *const Context,
    window: *mut c_void,
    width: u32,
    height: u32,
    out: *mut *mut Target,
) -> i32 {
    guarded(|| {
        let context = unsafe { require(context, "context") }?;
        // SAFETY: the caller promises an ANativeWindow.
        write_out(out, unsafe { Target::from_android_window(context, window, width, height) }?)
    })
}

/// A target drawing into a texture that `skgr_target_read_pixels` reads back.
///
/// # Safety
/// Handles are null or live ones from this library.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn skgr_target_create_offscreen(context: *const Context, width: u32, height: u32, out: *mut *mut Target) -> i32 {
    guarded(|| {
        let context = unsafe { require(context, "context") }?;
        write_out(out, Target::offscreen(context, width, height)?)
    })
}

/// Follows the drawable's size in pixels.
///
/// # Safety
/// Handles are null or live ones from this library.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn skgr_target_resize(context: *const Context, target: *mut Target, width: u32, height: u32) -> i32 {
    guarded(|| unsafe { require_mut(target, "target") }?.resize(unsafe { require(context, "context") }?, width, height))
}

/// 4 with MSAA, 1 without.
///
/// # Safety
/// Handles are null or live ones from this library.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn skgr_target_sample_count(target: *const Target) -> u32 {
    unsafe { require(target, "target") }.map_or(0, Target::sample_count)
}

/// Draws one frame and presents it (surfaces). `scene` may be null: the frame is cleared to
/// the background.
///
/// # Safety
/// Handles are null or live ones from this library.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn skgr_target_draw(
    context: *const Context,
    target: *mut Target,
    scene: *const Scene,
    frame: *const FrameInput,
    palette: *const Palette,
) -> i32 {
    guarded(|| {
        let context = unsafe { require(context, "context") }?;
        let target = unsafe { require_mut(target, "target") }?;
        // SAFETY: null or a scene from skgr_scene_create.
        let scene = unsafe { scene.as_ref() };
        target.draw(context, scene, unsafe { require(frame, "frame") }?, unsafe { require(palette, "palette") }?)
    })
}

/// Copies an offscreen target's pixels (RGBA8, sRGB, rows top to bottom) into `pixels`,
/// which holds `width * height * 4` bytes.
///
/// # Safety
/// `pixels` holds `capacity` bytes.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn skgr_target_read_pixels(context: *const Context, target: *const Target, pixels: *mut u8, capacity: usize) -> i32 {
    guarded(|| {
        let read = unsafe { require(target, "target") }?.read_pixels(unsafe { require(context, "context") }?)?;
        if pixels.is_null() || capacity < read.len() {
            return Err(Error::InvalidArgument(format!("the buffer holds {capacity} bytes; {} needed", read.len())));
        }
        // SAFETY: checked against capacity, which the caller promises.
        unsafe { std::ptr::copy_nonoverlapping(read.as_ptr(), pixels, read.len()) };
        Ok(())
    })
}

/// # Safety
/// `target` is null or from one of the `skgr_target_create_*` calls.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn skgr_target_destroy(target: *mut Target) {
    if !target.is_null() {
        // SAFETY: made by Box::into_raw in a skgr_target_create_* call.
        drop(unsafe { Box::from_raw(target) });
    }
}

/// Fills a palette with defaults (white lines, every line type visible).
///
/// # Safety
/// `palette` points to writable memory for one palette.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn skgr_palette_init(palette: *mut Palette) {
    if !palette.is_null() {
        // SAFETY: the caller promises room for one palette.
        unsafe { palette.write(Palette::default()) };
    }
}

/// Fills a frame with defaults (identity matrices, nothing drawn).
///
/// # Safety
/// `frame` points to writable memory for one frame.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn skgr_frame_init(frame: *mut FrameInput) {
    if !frame.is_null() {
        // SAFETY: the caller promises room for one frame.
        unsafe { frame.write(FrameInput::default()) };
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn null_handles_fail_with_a_message() {
        // SAFETY: null handles are allowed and rejected.
        let status =
            unsafe { skgr_target_draw(std::ptr::null(), std::ptr::null_mut(), std::ptr::null(), std::ptr::null(), std::ptr::null()) };
        assert_eq!(status, SKGR_ERR_INVALID_ARGUMENT);
        // SAFETY: the library returns a NUL-terminated string.
        let message = unsafe { std::ffi::CStr::from_ptr(skgr_last_error()) }.to_string_lossy().into_owned();
        assert!(message.contains("context is null"), "{message}");
        // SAFETY: null is allowed.
        unsafe {
            assert_eq!(skgr_scene_gpu_bytes(std::ptr::null()), 0);
            skgr_scene_destroy(std::ptr::null_mut());
        }
    }

    #[test]
    fn defaults_fill_plain_c_structs() {
        let mut palette = std::mem::MaybeUninit::<Palette>::uninit();
        let mut frame = std::mem::MaybeUninit::<FrameInput>::uninit();
        // SAFETY: room for one of each.
        let (palette, frame) = unsafe {
            skgr_palette_init(palette.as_mut_ptr());
            skgr_frame_init(frame.as_mut_ptr());
            (palette.assume_init(), frame.assume_init())
        };
        assert_eq!(palette.visible, [1; 256]);
        assert_eq!(frame.move_count, 0);
        assert_eq!(skgr_abi_version(), SKGR_ABI_VERSION);
    }
}
